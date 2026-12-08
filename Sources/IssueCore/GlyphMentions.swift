import Foundation

/// Finds glyph names written in Glyphs' slash notation (`/a`, `/T/o`,
/// `/adieresis.ss01`) in issue titles and bodies, and the master a run of
/// them is in when one is named before it (`@Bold/a/b`). A `*` in a name
/// stands for any characters (`/*.subs`, `/a*`): a pattern, which names
/// every glyph it matches.
///
/// The scan is deliberately permissive; callers validate the candidates
/// against the glyphs and masters that actually exist in the font, which
/// removes stray matches such as path segments.
public enum GlyphMentions {

    /// A glyph name in slash notation.
    public struct Mention: Equatable {
        /// The name, or a pattern (`*.subs`) with `*` for any characters,
        /// also where the text escapes it as markdown does (`/\*.subs`).
        public let name: String
        /// `/name`, in UTF-16 units of the text (as NSString counts).
        public let range: NSRange
        /// The master named before the run (`Bold` in `@Bold/a/b`); nil
        /// for a plain `/a`.
        public let master: Master?

        /// Whether the name is a pattern (`*.subs`) rather than a name.
        public var isPattern: Bool { GlyphMentions.isPattern(name) }
    }

    /// A master as written after `@`, and where `@Bold` is.
    public struct Master: Equatable {
        public let name: String
        public let range: NSRange
    }

    /// Every candidate in order, repeats included.
    public static func mentions(in text: String) -> [Mention] {
        let scalars = Array(text.unicodeScalars)
        let n = scalars.count
        // Each scalar's UTF-16 offset, and the end's.
        var offsets = [0]
        offsets.reserveCapacity(n + 1)
        for scalar in scalars { offsets.append(offsets[offsets.count - 1] + scalar.utf16.count) }
        func range(_ start: Int, _ end: Int) -> NSRange {
            NSRange(location: offsets[start], length: offsets[end] - offsets[start])
        }

        var result: [Mention] = []
        // Whether a `*` earlier on the line opened emphasis that hasn't
        // closed (`*see /a*`, `**/a**`): stars right after a name then close
        // it rather than being part of the name.
        var emphasis = false
        var i = 0
        while i < n {
            var master: Master?
            if scalars[i] == "@", let slash = masterEnd(at: i, in: scalars) {
                master = Master(name: String(String.UnicodeScalarView(scalars[(i + 1)..<slash])), range: range(i, slash))
                i = slash
            } else if scalars[i] == "*" {
                var end = i
                while end < n, scalars[end] == "*" { end += 1 }
                if i == 0 || scalars[i - 1] != "\\" {
                    let spaceBefore = i == 0 || isWhitespace(scalars[i - 1])
                    let spaceAfter = end == n || isWhitespace(scalars[end])
                    if emphasis, !spaceBefore {
                        emphasis = false
                    } else if !spaceAfter {
                        emphasis = true
                    }
                }
                i = end
                continue
            } else if scalars[i] != "/" {
                if CharacterSet.newlines.contains(scalars[i]) { emphasis = false }
                i += 1
                continue
            } else if blocksMention(before: i, in: scalars) {
                // Part of a word, path or URL (`and/or`, `https://…`): skip the whole run.
                i += 1
                while i < n, isNameCharacter(scalars[i]) || scalars[i] == "/" || scalars[i] == "*" { i += 1 }
                continue
            }
            // A run of one or more `/name` segments.
            while i < n, scalars[i] == "/" {
                // Name characters and `*`, or `\*` as markdown escapes it.
                var characters: [(scalar: Unicode.Scalar, escaped: Bool, end: Int)] = []
                var j = i + 1
                while j < n {
                    if isNameCharacter(scalars[j]) || scalars[j] == "*" {
                        characters.append((scalars[j], false, j + 1))
                        j += 1
                    } else if scalars[j] == "\\", j + 1 < n, scalars[j + 1] == "*" {
                        characters.append(("*", true, j + 2))
                        j += 2
                    } else {
                        break
                    }
                }
                if characters.isEmpty {
                    i = j
                    break
                }
                // Sentence punctuation directly after a name ("… see /a."),
                // and stars that close emphasis ("*see /a*").
                var count = characters.count
                while count > 0 {
                    let last = characters[count - 1]
                    if last.scalar == "." || last.scalar == "-" {
                        count -= 1
                    } else if emphasis, last.scalar == "*", !last.escaped {
                        count -= 1
                        if count == 0 || characters[count - 1].scalar != "*" { emphasis = false }
                    } else {
                        break
                    }
                }
                let kept = characters[..<count]
                // A name starts with a letter or `_`, a pattern may start
                // with `*`; either needs a letter, digit or `_` (not `/*`).
                if let first = kept.first, first.scalar == "*" || isNameStart(first.scalar),
                   kept.contains(where: { isNameStart($0.scalar) || ("0"..."9").contains($0.scalar) }) {
                    let name = String(String.UnicodeScalarView(kept.map(\.scalar)))
                    result.append(Mention(name: name, range: range(i, kept[kept.count - 1].end), master: master))
                }
                i = j
            }
        }
        return result
    }

    /// Glyphs written together, `/a/b/c` or `@Bold/a/b/c`: a string of
    /// glyphs as an Edit tab shows it, in order, repeats included.
    public struct Run: Equatable {
        public let mentions: [Mention]

        /// The master the run follows; nil for a plain run.
        public var master: Master? { mentions.first?.master }
        public var names: [String] { mentions.map(\.name) }
    }

    /// The runs `mentions(in:)` are in, in order.
    public static func runs(in text: String) -> [Run] {
        runs(of: mentions(in: text))
    }

    /// Mentions in runs: those after the same `@master`, and plain ones
    /// that follow each other without a gap (`/a/b`, not `/a /b`).
    public static func runs(of mentions: [Mention]) -> [Run] {
        var runs: [[Mention]] = []
        for mention in mentions {
            if let previous = runs.last?.last, continues(previous, with: mention) {
                runs[runs.count - 1].append(mention)
            } else {
                runs.append([mention])
            }
        }
        return runs.map(Run.init)
    }

    private static func continues(_ previous: Mention, with next: Mention) -> Bool {
        if let master = next.master { return previous.master == master }
        return previous.master == nil && next.range.location == NSMaxRange(previous.range)
    }

    /// Glyph names written without a master, in order of first appearance,
    /// without duplicates.
    public static func names(in text: String) -> [String] {
        var seen = Set<String>()
        return mentions(in: text).compactMap { mention in
            mention.master == nil && seen.insert(mention.name).inserted ? mention.name : nil
        }
    }

    /// What to put in place of `range` (UTF-16) in `text` to mention
    /// `names` (`/a/b`), in `master` as written after `@` (`@Bold/a/b`) if
    /// one is given. Where the caret is already in a run of that master
    /// (`@Bold/a|`, `@Bold/|`), the run goes on (`/b`) without naming it
    /// again. Otherwise a space comes first unless the text starts or a
    /// space is there. No space follows, unless the text after would run
    /// into the last name (or, outside a run, join the mention).
    public static func insertion(of names: [String], master: String?, replacing range: NSRange, in text: String) -> String {
        guard !names.isEmpty else { return "" }
        let mention = names.map { "/" + $0 }.joined()
        let ns = text as NSString
        let location = range.location
        // The text as it will be around the insertion, the selection gone.
        let remaining = ns.replacingCharacters(in: range, with: "") as NSString
        func scalar(at index: Int) -> Unicode.Scalar? {
            guard index >= 0, index < remaining.length else { return nil }
            return Unicode.Scalar(remaining.character(at: index))
        }
        /// Whether `insertion` at the caret would put its first glyph, whose
        /// `/` is at `slash`, in `master`.
        func joinsRun(_ insertion: String, slash: Int) -> Bool {
            guard let master else { return false }
            let joined = remaining.replacingCharacters(in: NSRange(location: location, length: 0), with: insertion + " ")
            return mentions(in: joined).contains {
                $0.range.location == slash && $0.master.map { Self.master($0.name, matches: master) } == true
            }
        }

        let previous = scalar(at: location - 1)
        // Whether what follows would lengthen the last name: letters or
        // digits, not just sentence punctuation (“/a.”).
        var runsOn = false
        var index = location
        while let next = scalar(at: index), isNameCharacter(next) {
            if next != ".", next != "-" { runsOn = true; break }
            index += 1
        }
        // `@Bold/|`, as a master's suggestion leaves it: the slash is there.
        if previous == "/", joinsRun(String(mention.dropFirst()), slash: location - 1) {
            return String(mention.dropFirst()) + (runsOn ? " " : "")
        }
        // Not after a sentence's full stop, `@Bold/a.|`, though it would join.
        let inRun = previous != "." && previous != "-" && joinsRun(mention, slash: location)
        var before = ""
        if !inRun, let previous, !CharacterSet.whitespacesAndNewlines.contains(previous) { before = " " }
        let after = runsOn || (!inRun && scalar(at: location) == "/") ? " " : ""
        let prefix = inRun ? "" : master.map { "@" + $0 } ?? ""
        return before + prefix + mention + after
    }

    // MARK: - Patterns

    /// Whether a mentioned name is a pattern (`*.subs`, `a*`), with `*`
    /// for any characters.
    public static func isPattern(_ name: String) -> Bool {
        name.contains("*")
    }

    /// Whether the glyph name `name` matches `pattern`, in which `*` stands
    /// for any characters, none included: `*.subs` matches `two.subs` and
    /// `a.ss01.subs`, `a*` matches `a`, `aacute` and `a.ss01`. Without a
    /// `*`, only the name itself matches. Case counts, as in glyph names.
    public static func name(_ name: String, matches pattern: String) -> Bool {
        let parts = pattern.split(separator: "*", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return name == pattern }
        guard name.hasPrefix(parts[0]) else { return false }
        var rest = name.dropFirst(parts[0].count)
        for part in parts.dropFirst().dropLast() where !part.isEmpty {
            guard let found = rest.range(of: part, options: .literal) else { return false }
            rest = rest[found.upperBound...]
        }
        return rest.hasSuffix(parts[parts.count - 1])
    }

    /// The names among `names` that `pattern` matches, in their order.
    public static func names(matching pattern: String, in names: [String]) -> [String] {
        names.filter { name($0, matches: pattern) }
    }

    /// Whether a master written after `@` names the master `name`: the same
    /// letters and digits in any case, so `@Bold-Italic`, `@BoldItalic`
    /// and `@bold_italic` all name “Bold Italic”.
    public static func master(_ written: String, matches name: String) -> Bool {
        let key = masterKey(written)
        return !key.isEmpty && key == masterKey(name)
    }

    /// How to write the master `name` after `@`: with a hyphen for each run
    /// of spaces or other characters a mention can't hold (“Bold Italic” →
    /// `Bold-Italic`). Nil if none of its characters can be written.
    public static func written(master name: String) -> String? {
        var result = String.UnicodeScalarView()
        var gap = false
        for scalar in name.unicodeScalars {
            if isMasterCharacter(scalar) {
                if gap, !result.isEmpty { result.append("-") }
                gap = false
                result.append(scalar)
            } else {
                gap = true
            }
        }
        return result.isEmpty ? nil : String(result)
    }

    /// A master name's letters and digits, lowercased: what written and
    /// actual names are compared by.
    public static func masterKey(_ name: String) -> String {
        let scalars = name.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars
        return String(String.UnicodeScalarView(scalars.filter(CharacterSet.alphanumerics.contains)))
    }

    private static func blocksMention(before index: Int, in scalars: [Unicode.Scalar]) -> Bool {
        guard index > 0 else { return false }
        let previous = scalars[index - 1]
        if isNameCharacter(previous) { return true }
        if ":/~\\@#".unicodeScalars.contains(previous) { return true }
        // Markdown link target: `[text](/docs/a)`.
        if previous == "(", index > 1, scalars[index - 2] == "]" { return true }
        return false
    }

    /// Where the `/` is that ends the master after the `@` at `index`
    /// (`@Bold/a`): the `@` doesn't follow a word (an e-mail address), and
    /// a master name and a slash follow it.
    private static func masterEnd(at index: Int, in scalars: [Unicode.Scalar]) -> Int? {
        if index > 0 {
            let previous = scalars[index - 1]
            if isMasterCharacter(previous) || ":/~\\@#".unicodeScalars.contains(previous) { return nil }
        }
        var end = index + 1
        while end < scalars.count, isMasterCharacter(scalars[end]) { end += 1 }
        guard end > index + 1, end < scalars.count, scalars[end] == "/" else { return nil }
        return end
    }

    /// Letters and digits of any script, `.`, `_` and `-`: what a master is
    /// written with after `@` (`@Bold-Italic`, `@Médium`).
    static func isMasterCharacter(_ c: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(c) || "._-".unicodeScalars.contains(c)
    }

    private static func isWhitespace(_ c: Unicode.Scalar) -> Bool {
        CharacterSet.whitespacesAndNewlines.contains(c)
    }

    static func isNameCharacter(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "a"..."z", "A"..."Z", "0"..."9", ".", "_", "-": return true
        default: return false
        }
    }

    static func isNameStart(_ c: Unicode.Scalar) -> Bool {
        switch c {
        case "a"..."z", "A"..."Z", "_": return true
        default: return false
        }
    }
}

public enum GlyphRelation {

    /// Whether an issue that mentions `name` concerns `base`: `name` is
    /// `base` itself, a suffixed variant of it (`a.ss01` for `a`), or uses
    /// `base` (or one of its variants) as a component.
    ///
    /// - Parameter components: the component names of a glyph, traversing
    ///   nested components.
    public static func name(_ name: String, relatesTo base: String, components: (String) -> [String]) -> Bool {
        if isVariant(name, of: base) { return true }
        return components(name).contains { isVariant($0, of: base) }
    }

    static func isVariant(_ name: String, of base: String) -> Bool {
        name == base || name.hasPrefix(base + ".")
    }
}
