import AppKit
import SwiftUI

/// Renders an issue or comment body. `/glyphname` mentions that exist in the
/// font become links that open the glyph in a new Edit tab, in the master
/// named before them (`@Bold/a`); a pattern (`/*.subs`) opens every glyph
/// it matches. `@Bold` opens its glyphs as a string, as
/// ⌥-clicking any of a run's glyphs does. `tag:wip` and `color:red` open
/// the glyphs with that tag or color. Issues, commits, people and web
/// addresses become links as on GitHub (References).
struct MarkdownView: View {
    let markdown: String?
    let html: String?
    /// Glyph names to link (already validated against the font); a
    /// pattern is linked if it matches one.
    let glyphNames: Set<String>
    /// The font's masters, for glyphs mentioned in one.
    var masters: [FontMaster] = []
    /// A tag or color as the font has it (IssuesModel.collectionInFont),
    /// nil for one that isn't about the font: those aren't links.
    var collectionInFont: (GlyphCollection) -> GlyphCollection? = { _ in nil }
    var fontSize: CGFloat = 13
    var imageMaxWidth: CGFloat?
    /// The repository `#12` and bare SHAs refer to.
    var repo: GitHubRepo?
    /// Opens glyphs a link points to.
    let open: (GlyphLink) -> Void
    /// Opens a link in the panel, if it can (one of the repository's
    /// issues); otherwise it opens in the browser.
    var openLink: ((URL) -> Bool)?
    /// Checks or unchecks a task (by its number in the text), as clicking
    /// its box does on GitHub. Without it the boxes only show.
    var setTask: ((Int, Bool) -> Void)?
    /// Boxes clicked and still being saved, which show as clicked.
    var pendingTasks: [Int: Bool] = [:]

    var body: some View {
        let blocks = MarkdownParser.blocks(from: markdown ?? "")
        let imageSources = html.map(MarkdownParser.imageSources(inHTML:)) ?? []
        let linked = html.map(References.Linked.init(html:))
        let numbered = number(blocks)

        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty {
                Text("No description provided.")
                    .italic()
                    .foregroundColor(Style.secondaryText)
            }
            ForEach(numbered, id: \.index) { item in
                view(for: item.block, taskOrdinal: item.taskOrdinal, imageSource: item.imageOrdinal.flatMap { imageSources.indices.contains($0) ? imageSources[$0] : nil }, linked: linked)
            }
        }
        .font(.system(size: fontSize))
        .foregroundColor(Style.text)
        .lineSpacing(fontSize * 0.4)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == GlyphLink.scheme {
                switch GlyphLink(url: url) {
                // ⌥-click: the run the glyph is in, as a string.
                case .glyph(_, let master, let run) where run.count > 1 && NSEvent.modifierFlags.contains(.option):
                    open(.run(run, master: master))
                case let link?:
                    open(link)
                case nil:
                    break
                }
                return .handled
            }
            if let openLink, openLink(url) { return .handled }
            return .systemAction
        })
    }

    private struct NumberedBlock {
        let index: Int
        let block: MarkdownBlock
        var imageOrdinal: Int?
        var taskOrdinal: Int?
    }

    private func number(_ blocks: [MarkdownBlock]) -> [NumberedBlock] {
        var imageCount = 0
        var taskCount = 0
        return blocks.enumerated().map { index, block in
            switch block {
            case .image:
                defer { imageCount += 1 }
                return NumberedBlock(index: index, block: block, imageOrdinal: imageCount)
            case .task:
                defer { taskCount += 1 }
                return NumberedBlock(index: index, block: block, taskOrdinal: taskCount)
            default:
                return NumberedBlock(index: index, block: block)
            }
        }
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock, taskOrdinal: Int?, imageSource: String?, linked: References.Linked?) -> some View {
        let inline = { (text: String) in self.inline(text, linked: linked) }
        switch block {
        case .paragraph(let text):
            Text(inline(text))
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let text):
            Text(inline(text))
                .font(.system(size: level <= 1 ? fontSize + 3 : (level == 2 ? fontSize + 1.5 : fontSize), weight: .semibold))
                .padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        case .listItem(let marker, let text, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).foregroundColor(Style.secondaryText)
                Text(inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 14)
        case .task(let checked, let text, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                taskBox(checked: taskOrdinal.flatMap { pendingTasks[$0] } ?? checked, ordinal: taskOrdinal)
                Text(inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 14)
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Style.border)
                    .frame(width: 3)
                Text(inline(text))
                    .foregroundColor(Style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 11.5, design: .monospaced))
                    .fixedSize()
                    .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Style.cell))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Style.border, lineWidth: 1))
        case .image(let alt, let url):
            // The markdown URL is stable; the signed one from the HTML changes
            // with every response, so it is only used to load the image.
            IssueImage(key: url, url: URL(string: imageSource ?? url), alt: alt)
                .frame(maxWidth: imageMaxWidth ?? .infinity, alignment: .leading)
        case .rule:
            Rule()
        }
    }

    @ViewBuilder
    private func taskBox(checked: Bool, ordinal: Int?) -> some View {
        let box = Image(systemName: checked ? "checkmark.square.fill" : "square")
            .foregroundColor(checked ? .accentColor : Style.secondaryText)
        if let setTask, let ordinal {
            Button { setTask(ordinal, !checked) } label: { box.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help(checked ? "Uncheck" : "Check")
                .accessibilityLabel(checked ? "Done" : "Not done")
                .accessibilityAddTraits(.isButton)
        } else {
            box.accessibilityLabel(checked ? "Done" : "Not done")
        }
    }

    private func inline(_ text: String, linked: References.Linked?) -> AttributedString {
        var attributed = (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
        if let repo { linkReferences(in: &attributed, repo: repo, linked: linked) }
        linkGlyphMentions(in: &attributed)
        linkCollections(in: &attributed)
        return attributed
    }

    /// Links issues, commits, people and addresses as GitHub does, showing
    /// links to issues and commits shortened and SHAs in code type. Text in
    /// code or already in a link is left alone.
    private func linkReferences(in attributed: inout AttributedString, repo: GitHubRepo, linked: References.Linked?) {
        let plain = String(attributed.characters)
        // From the end, so the ranges before stay where they are.
        for match in References.find(in: plain, repo: repo, linked: linked).reversed() {
            guard let range = Self.range(match.range, of: plain, in: attributed) else { continue }
            let runs = attributed[range].runs
            if runs.contains(where: { $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true }) { continue }
            var replacement = AttributedString(match.display, attributes: runs.first?.attributes ?? AttributeContainer())
            replacement.link = match.url
            if match.isCommit {
                replacement.inlinePresentationIntent = (replacement.inlinePresentationIntent ?? []).union(.code)
            }
            attributed.replaceSubrange(range, with: replacement)
        }
    }

    /// Turns `/name` into a link for every glyph name that exists in the
    /// font, in the master before it (`@Bold/a`) if the font has that
    /// master; with another master, it isn't this font's glyph. `@Bold`
    /// links to its run's glyphs as one string.
    private func linkGlyphMentions(in attributed: inout AttributedString) {
        guard !glyphNames.isEmpty else { return }
        let plain = String(attributed.characters)
        for run in GlyphMentions.runs(in: plain) {
            var masterID: String?
            if let written = run.master {
                guard let found = masters.first(where: { GlyphMentions.master(written.name, matches: $0.name) }) else { continue }
                masterID = found.id
            }
            let mentions = run.mentions.filter { mention in
                mention.isPattern
                    ? glyphNames.contains { GlyphMentions.name($0, matches: mention.name) }
                    : glyphNames.contains(mention.name)
            }
            guard !mentions.isEmpty else { continue }
            let names = mentions.map(\.name)
            for mention in mentions {
                link(mention.range, of: plain, in: &attributed, to: .glyph(mention.name, master: masterID, run: names))
            }
            if let written = run.master {
                link(written.range, of: plain, in: &attributed, to: .run(names, master: masterID))
            }
        }
    }

    /// Turns `tag:wip` and `color:red` into links to their glyphs, where
    /// the font has any. In code they stay as written.
    private func linkCollections(in attributed: inout AttributedString) {
        let plain = String(attributed.characters)
        for mention in GlyphCollection.mentions(in: plain) {
            guard let found = collectionInFont(mention.collection) else { continue }
            link(mention.range, of: plain, in: &attributed, to: .collection(found), skippingCode: true)
        }
    }

    /// Links a range of `plain`, the text of `attributed`, unless it is in
    /// a link already: an address or reference keeps its own.
    private func link(_ range: NSRange, of plain: String, in attributed: inout AttributedString, to link: GlyphLink, skippingCode: Bool = false) {
        guard let url = link.url, let range = Self.range(range, of: plain, in: attributed) else { return }
        let runs = attributed[range].runs
        if runs.contains(where: { $0.link != nil }) { return }
        if skippingCode, runs.contains(where: { $0.inlinePresentationIntent?.contains(.code) == true }) { return }
        attributed[range].link = url
    }

    /// Where a range of `plain`, the text of `attributed`, is in `attributed`.
    private static func range(_ range: NSRange, of plain: String, in attributed: AttributedString) -> Range<AttributedString.Index>? {
        guard let range = Range(range, in: plain) else { return nil }
        let start = attributed.characters.index(attributed.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
        let end = attributed.characters.index(start, offsetBy: plain.distance(from: range.lowerBound, to: range.upperBound))
        return start..<end
    }
}

/// Loaded issue images, keyed by their markdown URL so that a refresh (which
/// brings new signed URLs) doesn't load them again or shift the page.
@MainActor
final class IssueImageCache {
    static let shared = IssueImageCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: NSImage, for key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

/// An attached image, shown as it is: no frame, no caption.
private struct IssueImage: View {
    let key: String
    let url: URL?
    let alt: String
    @State private var loaded: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image = loaded ?? IssueImageCache.shared.image(for: key) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .onTapGesture { if let url { NSWorkspace.shared.open(url) } }
                    .help("Open image")
                    .accessibilityLabel(label)
            } else if failed {
                status(symbol: "photo", text: "Image couldn’t be loaded")
            } else {
                status(symbol: nil, text: "Loading image…")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: key) { await load() }
    }

    private var label: String {
        if !alt.isEmpty { return alt }
        return url?.lastPathComponent ?? "Image"
    }

    private func load() async {
        if let cached = IssueImageCache.shared.image(for: key) {
            loaded = cached
            return
        }
        guard let url else {
            failed = true
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let image = NSImage(data: data) else {
                failed = true
                return
            }
            IssueImageCache.shared.store(image, for: key)
            loaded = image
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func status(symbol: String?, text: String) -> some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text)
        }
        .font(.system(size: 11))
        .foregroundColor(Style.secondaryText)
        .padding(.vertical, 4)
    }
}
