import Foundation

/// Glyphs named by how they are marked in the font rather than by name:
/// `tag:wip` for those tagged “wip”, `color:red` (or `colour:red`) for
/// those with the red color label, `color:custom` for those with a color
/// of their own.
///
/// Tags are compared as masters are: by their letters and digits in any
/// case, so `tag:needs-review` names the tag “Needs Review”. Which tags
/// exist is up to the font; callers check.
public enum GlyphCollection: Hashable {
    /// A tag, as written after `tag:` or as the font spells it.
    case tag(String)
    case color(LabelColor)
    /// Glyphs with a color of their own rather than one of the labels.
    case customColor

    /// The color labels Glyphs offers, by their index there (GSLabelColor).
    public enum LabelColor: Int, CaseIterable {
        case red, orange, brown, yellow, lightGreen, darkGreen, lightBlue, darkBlue, purple, magenta, lightGray, charcoal

        /// As Glyphs names it: “Light Green”.
        public var name: String {
            switch self {
            case .red: return "Red"
            case .orange: return "Orange"
            case .brown: return "Brown"
            case .yellow: return "Yellow"
            case .lightGreen: return "Light Green"
            case .darkGreen: return "Dark Green"
            case .lightBlue: return "Light Blue"
            case .darkBlue: return "Dark Blue"
            case .purple: return "Purple"
            case .magenta: return "Magenta"
            case .lightGray: return "Light Gray"
            case .charcoal: return "Charcoal"
            }
        }

        /// As written after `color:`: `light-green`.
        public var written: String { name.lowercased().replacingOccurrences(of: " ", with: "-") }

        /// The color `written` (after `color:`) names: its name in any case,
        /// with or without hyphens (`light-green`, `LightGreen`), the name
        /// Glyphs' API gives it (`green`, `cyan`, `blue`, `violet`, `rose`,
        /// `gray`, `black`), or its index (`0` to `11`).
        public init?(written: String) {
            let key = GlyphMentions.masterKey(written)
            if let index = Int(key), let color = LabelColor(rawValue: index) {
                self = color
                return
            }
            let aliases: [String: LabelColor] = [
                "green": .lightGreen, "cyan": .lightBlue, "blue": .darkBlue, "violet": .purple,
                "rose": .magenta, "pink": .magenta, "gray": .lightGray, "grey": .lightGray,
                "lightgrey": .lightGray, "black": .charcoal,
            ]
            if let color = LabelColor.allCases.first(where: { GlyphMentions.masterKey($0.name) == key }) ?? aliases[key] {
                self = color
            } else {
                return nil
            }
        }
    }

    /// How it is written in a text: `tag:wip`, `color:light-green`,
    /// `color:custom`. Characters a tag can't be written with become
    /// hyphens (“needs review” → `tag:needs-review`); nil for a tag of
    /// none but those.
    public var written: String? {
        switch self {
        case .tag(let name): return GlyphMentions.written(master: name).map { "tag:" + $0 }
        case .color(let color): return "color:" + color.written
        case .customColor: return "color:custom"
        }
    }

    /// Whether `tag:written` names the tag `name`.
    public static func tag(_ written: String, matches name: String) -> Bool {
        GlyphMentions.master(written, matches: name)
    }

    // MARK: - In texts

    /// A collection named in a text, and where (UTF-16, as NSString counts).
    public struct Mention: Equatable {
        public let collection: GlyphCollection
        public let range: NSRange
    }

    /// The keys a collection is written after: `tag:`, and `color:` or
    /// `colour:`.
    public enum Key: String, CaseIterable {
        case tag = "tag:"
        case color = "color:"
        case colour = "colour:"
    }

    /// Every `tag:…` and `color:…` (or `colour:…`) in `text`, in order. The key is a word
    /// of its own (not `hashtag:` or a URL's `…/tag:`, not in `` `code` ``),
    /// in any case, and what follows is letters and digits of any script,
    /// `.`, `_` and `-`, without a sentence's closing full stop. Colors
    /// that don't exist are left out.
    public static func mentions(in text: String) -> [Mention] {
        let scalars = Array(text.unicodeScalars)
        var offsets = [0]
        offsets.reserveCapacity(scalars.count + 1)
        for scalar in scalars { offsets.append(offsets[offsets.count - 1] + scalar.utf16.count) }

        var result: [Mention] = []
        var i = 0
        while i < scalars.count {
            guard canStart(after: i > 0 ? scalars[i - 1] : nil),
                  let key = key(at: i, in: scalars) else {
                i += 1
                continue
            }
            let start = i + key.rawValue.unicodeScalars.count
            var end = start
            while end < scalars.count, GlyphMentions.isMasterCharacter(scalars[end]) { end += 1 }
            let next = end
            while end > start, scalars[end - 1] == "." || scalars[end - 1] == "-" { end -= 1 }
            let value = String(String.UnicodeScalarView(scalars[start..<end]))
            if let collection = collection(key, value) {
                let range = NSRange(location: offsets[i], length: offsets[end] - offsets[i])
                result.append(Mention(collection: collection, range: range))
            }
            i = max(next, i + 1)
        }
        return result
    }

    /// What `key` and the text after it name, if anything.
    public static func collection(_ key: Key, _ value: String) -> GlyphCollection? {
        guard !GlyphMentions.masterKey(value).isEmpty else { return nil }
        switch key {
        case .tag:
            return .tag(value)
        case .color, .colour:
            if GlyphMentions.masterKey(value) == "custom" { return .customColor }
            return LabelColor(written: value).map(GlyphCollection.color)
        }
    }

    /// Whether a key may start after `previous` (nil: the text's start):
    /// not inside a word, a path or address, or after a code span's tick.
    public static func canStart(after previous: Unicode.Scalar?) -> Bool {
        guard let previous else { return true }
        return !GlyphMentions.isMasterCharacter(previous) && !":/~\\@#`".unicodeScalars.contains(previous)
    }

    private static func key(at index: Int, in scalars: [Unicode.Scalar]) -> Key? {
        Key.allCases.first { key in
            let keyScalars = Array(key.rawValue.unicodeScalars)
            guard index + keyScalars.count <= scalars.count else { return false }
            return zip(keyScalars, scalars[index..<(index + keyScalars.count)]).allSatisfy { expected, actual in
                String(actual).lowercased() == String(expected)
            }
        }
    }
}

/// What a glyph link in a shown text opens, as the URL a text link needs.
public enum GlyphLink: Equatable {
    /// One glyph, in the master with this id (nil: the current one), with
    /// the run it is written in, which ⌥-click opens.
    case glyph(String, master: String?, run: [String])
    /// A run as a string of glyphs, repeats included: `@Bold` in
    /// `@Bold/a/b/c`.
    case run([String], master: String?)
    /// The glyphs with a tag or a color.
    case collection(GlyphCollection)

    public static let scheme = "glyphs-issue-glyph"

    /// `glyphs-issue-glyph:glyph?name=a&master=…&run=a/b/c`, `…:run?…`,
    /// `…:tag?name=wip`, `…:color?name=red`.
    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        var items: [URLQueryItem] = []
        switch self {
        case .glyph(let name, let master, let run):
            components.path = "glyph"
            items.append(URLQueryItem(name: "name", value: name))
            if let master { items.append(URLQueryItem(name: "master", value: master)) }
            if !run.isEmpty { items.append(URLQueryItem(name: "run", value: run.joined(separator: "/"))) }
        case .run(let names, let master):
            components.path = "run"
            if let master { items.append(URLQueryItem(name: "master", value: master)) }
            items.append(URLQueryItem(name: "run", value: names.joined(separator: "/")))
        case .collection(.tag(let name)):
            components.path = "tag"
            items.append(URLQueryItem(name: "name", value: name))
        case .collection(.color(let color)):
            components.path = "color"
            items.append(URLQueryItem(name: "name", value: color.written))
        case .collection(.customColor):
            components.path = "color"
            items.append(URLQueryItem(name: "name", value: "custom"))
        }
        components.queryItems = items
        return components.url
    }

    public init?(url: URL) {
        guard url.scheme == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        func item(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value
        }
        let run = item("run").map { $0.split(separator: "/").map(String.init) } ?? []
        switch components.path {
        case "glyph":
            guard let name = item("name"), !name.isEmpty else { return nil }
            self = .glyph(name, master: item("master"), run: run)
        case "run":
            guard !run.isEmpty else { return nil }
            self = .run(run, master: item("master"))
        case "tag":
            guard let name = item("name"), !name.isEmpty else { return nil }
            self = .collection(.tag(name))
        case "color":
            guard let name = item("name"), let collection = GlyphCollection.collection(.color, name) else { return nil }
            self = .collection(collection)
        default:
            return nil
        }
    }
}
