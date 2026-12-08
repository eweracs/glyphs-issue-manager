import AppKit

/// The font, glyph and master the user is working on, read from Glyphs.
///
/// `-currentFontDocument` tracks the frontmost *font* document the way
/// `Glyphs.font` does in the Python API, also while our panel is key.
/// `GSDocument` is only forward-declared in the public headers, so it is
/// called dynamically; the object is a real `NSDocument` at runtime.
enum GlyphsContext {

    static func currentDocument() -> NSDocument? {
        let selector = NSSelectorFromString("currentFontDocument")
        guard let app = NSApp, app.responds(to: selector) else { return nil }
        return app.perform(selector)?.takeUnretainedValue() as? NSDocument
    }

    static func font(of document: NSDocument?) -> GSFont? {
        document?.value(forKey: "font") as? GSFont
    }

    static func windowController(of document: NSDocument?) -> GSWindowController? {
        document?.windowControllers.lazy.compactMap { $0 as? GSWindowController }.first
    }

    private static func selectedLayers(in wc: GSWindowController) -> [GSLayer] {
        (wc.selectedLayers as NSArray?)?.compactMap { $0 as? GSLayer } ?? []
    }

    /// The glyph being edited (Edit view) or selected (Font view).
    static func currentGlyphName(in document: NSDocument?) -> String? {
        guard let wc = windowController(of: document) else { return nil }
        if let layer = wc.activeLayer { return layer.parent?.name }
        return selectedLayers(in: wc).lazy.compactMap { $0.parent?.name }.first
    }

    /// The glyphs selected in the Font view, or in the Edit view's text in
    /// their order there; the glyph being edited when nothing else is.
    static func selectedGlyphNames(in document: NSDocument?) -> [String] {
        guard let wc = windowController(of: document) else { return [] }
        let names = selectedLayers(in: wc).compactMap { $0.parent?.name }
        if !names.isEmpty { return names }
        return wc.activeLayer?.parent?.name.map { [$0] } ?? []
    }

    static func currentMaster(in document: NSDocument?) -> GSFontMaster? {
        guard let font = font(of: document) else { return nil }
        let index = windowController(of: document).map { Int($0.masterIndex) } ?? 0
        return font.fontMaster(at: index) ?? font.fontMasters.first
    }

    /// The font's masters, in order.
    static func masters(in font: GSFont) -> [FontMaster] {
        font.fontMasters.map { FontMaster(id: $0.id, name: $0.name) }
    }

    /// The master `master` names, or the current one.
    static func master(_ master: FontMaster?, in document: NSDocument?) -> GSFontMaster? {
        if let master, let found = font(of: document)?.fontMaster(forId: master.id) { return found }
        return currentMaster(in: document)
    }

    // MARK: Glyphs

    static func glyphExists(_ name: String, in font: GSFont) -> Bool {
        font.glyph(forName: name) != nil
    }

    /// Every glyph's name, in the font's order.
    static func glyphNames(in font: GSFont) -> [String] {
        font.glyphs.compactMap { $0.name }
    }

    /// The glyphs a mentioned name names: the glyph of that name, if the
    /// font has it, or for a pattern (`*.subs`) every glyph it matches, in
    /// the font's order.
    static func glyphNames(named name: String, in font: GSFont) -> [String] {
        guard GlyphMentions.isPattern(name) else { return glyphExists(name, in: font) ? [name] : [] }
        return GlyphMentions.names(matching: name, in: glyphNames(in: font))
    }

    /// Component names of the glyph's layer in `masterID`, traversing nested components.
    static func componentNames(of name: String, in font: GSFont, masterID: String?) -> [String] {
        guard let layer = layer(of: name, in: font, masterID: masterID) else { return [] }
        return layer.componentNamesTraversingComponents
    }

    static func outline(of name: String, in font: GSFont, master: GSFontMaster?) -> GlyphOutline? {
        guard let layer = layer(of: name, in: font, masterID: master?.id) else { return nil }
        // Optional in Glyphs 4, not in Glyphs 3.
        let drawn: NSBezierPath? = layer.drawBezierPath()
        let path = drawn.flatMap { $0.isEmpty ? nil : $0 }
        let ascender = master?.ascender(for: layer) ?? CGFloat(font.unitsPerEm) * 0.8
        let descender = master?.descender(for: layer) ?? -CGFloat(font.unitsPerEm) * 0.2
        return GlyphOutline(
            path: path?.cgPathCompat,
            bounds: path?.bounds ?? .zero,
            advance: layer.width,
            ascender: ascender,
            descender: descender
        )
    }

    private static func layer(of name: String, in font: GSFont, masterID: String?) -> GSLayer? {
        guard let glyph = font.glyph(forName: name) else { return nil }
        let id = masterID ?? font.fontMasters.first?.id
        return id.flatMap { glyph.layer(forId: $0) }
    }

    // MARK: Tags and colors

    /// Every tag the font's glyphs have.
    static func tags(in font: GSFont) -> [String] {
        let tags: [String]? = font.allTags
        return (tags ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The names of the glyphs in `collection`, in the font's order.
    static func glyphNames(in collection: GlyphCollection, of font: GSFont) -> [String] {
        font.glyphs.compactMap { glyph in
            guard let name = glyph.name, contains(collection, glyph) else { return nil }
            return name
        }
    }

    /// The color a glyph with the label shows in, if one has it.
    static func color(of label: GlyphCollection.LabelColor, in font: GSFont) -> NSColor? {
        font.glyphs.lazy.first { labelIndex(of: $0) == label.rawValue }?.color
    }

    private static func contains(_ collection: GlyphCollection, _ glyph: GSGlyph) -> Bool {
        switch collection {
        case .tag(let tag):
            let tags: NSOrderedSet? = glyph.tags
            return tags?.array.contains { ($0 as? String).map { GlyphCollection.tag(tag, matches: $0) } == true } == true
        case .color(let label):
            return labelIndex(of: glyph) == label.rawValue
        case .customColor:
            return labelIndex(of: glyph) == nil && glyph.color != nil
        }
    }

    /// The glyph's color label (GSLabelColor), nil without one.
    private static func labelIndex(of glyph: GSGlyph) -> Int? {
        let index = Int(glyph.colorIndex.rawValue)
        return GlyphCollection.LabelColor(rawValue: index) != nil ? index : nil
    }

    // MARK: Actions

    /// Opens the glyphs in a new Edit tab, each in its master or else the
    /// current one, and brings the font window forward. Each glyph shows
    /// once, unless `keepingRepeats` (a run written as a string, `/n/o/n`).
    @discardableResult
    static func openTab(with glyphs: [MentionedGlyph], keepingRepeats: Bool = false) -> Bool {
        let document = currentDocument()
        guard let font = font(of: document), let wc = windowController(of: document) else {
            NSSound.beep()
            return false
        }
        let current = currentMaster(in: document)?.id
        var seen = Set<String>()
        let layers = glyphs.compactMap { glyph -> GSLayer? in
            let masterID = glyph.master?.id ?? current
            guard keepingRepeats || seen.insert((masterID ?? "") + "/" + glyph.name).inserted else { return nil }
            return layer(of: glyph.name, in: font, masterID: masterID)
        }
        guard !layers.isEmpty else {
            NSSound.beep()
            return false
        }
        wc.addTab(with: layers)
        wc.window?.makeKeyAndOrderFront(nil)
        return true
    }
}

/// A master of the font, as `@Bold/a` names it.
struct FontMaster: Hashable {
    let id: String
    let name: String

    /// How it is written after `@` (GlyphMentions.written(master:)).
    var written: String? { GlyphMentions.written(master: name) }
}

/// A glyph mentioned in an issue that is in the font: `/a`, or `@Bold/a`
/// in one of its masters.
struct MentionedGlyph: Hashable {
    let name: String
    /// Nil for a plain `/a`, which shows in the current master.
    let master: FontMaster?
}

/// A glyph's outline with the metrics needed to draw it at a consistent scale.
struct GlyphOutline {
    let path: CGPath?
    let bounds: CGRect
    let advance: CGFloat
    let ascender: CGFloat
    let descender: CGFloat
}

extension NSBezierPath {
    var cgPathCompat: CGPath {
        if #available(macOS 14, *) { return cgPath }
        let path = CGMutablePath()
        var points = [NSPoint](repeating: .zero, count: 3)
        for index in 0..<elementCount {
            let type = element(at: index, associatedPoints: &points)
            switch type {
            case .moveTo:
                path.move(to: points[0])
            case .lineTo:
                path.addLine(to: points[0])
            case .closePath:
                path.closeSubpath()
            default:
                path.addCurve(to: points[2], control1: points[0], control2: points[1])
            }
        }
        return path
    }
}
