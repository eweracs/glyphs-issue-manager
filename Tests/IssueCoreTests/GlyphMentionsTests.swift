import XCTest
@testable import IssueCore

final class GlyphMentionsTests: XCTestCase {

    func testFindsSlashNotation() {
        XCTAssertEqual(GlyphMentions.names(in: "Dots on /adieresis and /odieresis collide."), ["adieresis", "odieresis"])
        XCTAssertEqual(GlyphMentions.names(in: "Kerning /T/o/a is too tight"), ["T", "o", "a"])
        XCTAssertEqual(GlyphMentions.names(in: "ss01 not applied to /a.ss01 (see /aacute)."), ["a.ss01", "aacute"])
        XCTAssertEqual(GlyphMentions.names(in: "`/germandbls.cap` missing"), ["germandbls.cap"])
        XCTAssertEqual(GlyphMentions.names(in: "**/R** and /ka-deva"), ["R", "ka-deva"])
        XCTAssertEqual(GlyphMentions.names(in: "corner /_corner.inktrap"), ["_corner.inktrap"])
    }

    func testDeduplicatesInOrder() {
        XCTAssertEqual(GlyphMentions.names(in: "/a /b /a /c /b"), ["a", "b", "c"])
    }

    func testTrimsSentencePunctuation() {
        XCTAssertEqual(GlyphMentions.names(in: "Look at /udieresis."), ["udieresis"])
        XCTAssertEqual(GlyphMentions.names(in: "Look at /udieresis..."), ["udieresis"])
    }

    func testIgnoresWordsPathsAndURLs() {
        XCTAssertEqual(GlyphMentions.names(in: "and/or, T/o pairs"), [])
        XCTAssertEqual(GlyphMentions.names(in: "see https://github.com/acme/font/issues/3"), [])
        XCTAssertEqual(GlyphMentions.names(in: "in ~/fonts/halden or ./build/x"), [])
        XCTAssertEqual(GlyphMentions.names(in: "[docs](/docs/a)"), [])
        XCTAssertEqual(GlyphMentions.names(in: "1/2 and 3/4"), [])
        XCTAssertEqual(GlyphMentions.names(in: "a lone / slash, /123 and /.notdef"), [])
    }

    /// The insertion at the caret, marked `|` in `text`.
    private func insert(_ names: [String], master: String? = nil, at text: String) -> String {
        let location = (text as NSString).range(of: "|").location
        let plain = text.replacingOccurrences(of: "|", with: "")
        let insertion = GlyphMentions.insertion(of: names, master: master, replacing: NSRange(location: location, length: 0), in: plain)
        return (plain as NSString).replacingCharacters(in: NSRange(location: location, length: 0), with: insertion + "|")
    }

    func testInsertionHasNoSpaceAfter() {
        XCTAssertEqual(insert(["a"], at: "|"), "/a|")
        XCTAssertEqual(insert(["a"], at: "see |"), "see /a|")
        XCTAssertEqual(insert(["a", "b"], at: "see|"), "see /a/b|")
        XCTAssertEqual(insert(["a"], at: "see | here"), "see /a| here")
        XCTAssertEqual(insert(["a"], at: "see |here"), "see /a |here", "kept apart from a word")
        XCTAssertEqual(insert(["a"], at: "see |."), "see /a|.")
        XCTAssertEqual(insert(["a"], at: "see |.ss01"), "see /a |.ss01")
    }

    func testInsertionInMaster() {
        XCTAssertEqual(insert(["a"], master: "Bold", at: "|"), "@Bold/a|")
        XCTAssertEqual(insert(["a"], master: "Bold", at: "see|"), "see @Bold/a|")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "@Bold/a|"), "@Bold/a/b|", "the run goes on")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "@bold/a| and more"), "@bold/a/b| and more")
        XCTAssertEqual(insert(["b"], master: "Bold-Italic", at: "@BoldItalic/a|"), "@BoldItalic/a/b|")
        XCTAssertEqual(insert(["c"], master: "Bold", at: "@Bold/a|/b"), "@Bold/a/c|/b")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "@Bold/|"), "@Bold/b|", "after a master's suggestion")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "@Regular/a|"), "@Regular/a @Bold/b|")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "/a|"), "/a @Bold/b|")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "@Bold/a |"), "@Bold/a @Bold/b|", "a space ends the run")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "@Bold/a.|"), "@Bold/a. @Bold/b|")
        XCTAssertEqual(insert(["b"], master: "Bold", at: "|/a"), "@Bold/b |/a", "doesn't take in what follows")
        XCTAssertEqual(insert(["b"], at: "@Bold/a|"), "@Bold/a /b|", "a plain glyph leaves the run")
    }

    func testMasters() {
        let found = GlyphMentions.mentions(in: "@Bold/a/b.ss01 and @Regular/a, plain /c.")
        XCTAssertEqual(found.map(\.name), ["a", "b.ss01", "a", "c"])
        XCTAssertEqual(found.map(\.master?.name), ["Bold", "Bold", "Regular", nil])
        XCTAssertEqual(GlyphMentions.mentions(in: "(@Bold-Italic/a)").first?.master?.name, "Bold-Italic")
        XCTAssertEqual(GlyphMentions.mentions(in: "@Médium/a").first?.master?.name, "Médium")
        XCTAssertEqual(GlyphMentions.names(in: "@Bold/a /b"), ["b"], "names are the plain ones")
    }

    func testMasterRanges() {
        let text = "Heavier: @Bold/a/b."
        let string = text as NSString
        let found = GlyphMentions.mentions(in: text)
        XCTAssertEqual(found.map { string.substring(with: $0.range) }, ["/a", "/b"])
        XCTAssertEqual(found.first?.master.map { string.substring(with: $0.range) }, "@Bold")
        XCTAssertEqual(GlyphMentions.mentions(in: "é /a").first.map { ("é /a" as NSString).substring(with: $0.range) }, "/a")
    }

    func testNotMasters() {
        XCTAssertEqual(GlyphMentions.mentions(in: "mail lina@Bold/a"), [], "an e-mail address")
        XCTAssertEqual(GlyphMentions.mentions(in: "thanks @lina-s"), [], "a person")
        XCTAssertEqual(GlyphMentions.mentions(in: "@/a").map(\.master), [], "no master")
        XCTAssertEqual(GlyphMentions.mentions(in: "@Bold //a"), [], "not joined")
    }

    func testMasterNames() {
        XCTAssertTrue(GlyphMentions.master("Bold-Italic", matches: "Bold Italic"))
        XCTAssertTrue(GlyphMentions.master("bolditalic", matches: "Bold Italic"))
        XCTAssertTrue(GlyphMentions.master("Me\u{301}dium", matches: "Médium"))
        XCTAssertFalse(GlyphMentions.master("Bold", matches: "Bold Italic"))
        XCTAssertFalse(GlyphMentions.master("-", matches: "*"))
        XCTAssertEqual(GlyphMentions.written(master: "Bold Italic"), "Bold-Italic")
        XCTAssertEqual(GlyphMentions.written(master: "Regular (Display)"), "Regular-Display")
        XCTAssertEqual(GlyphMentions.written(master: "Médium"), "Médium")
        XCTAssertNil(GlyphMentions.written(master: "★"))
    }

    func testRuns() {
        func runs(_ text: String) -> [String] {
            GlyphMentions.runs(in: text).map { run in
                (run.master.map { "@" + $0.name } ?? "") + run.names.map { "/" + $0 }.joined()
            }
        }
        XCTAssertEqual(runs("Space /H/H/o/H/H and /n/o/n"), ["/H/H/o/H/H", "/n/o/n"], "repeats stay")
        XCTAssertEqual(runs("@Bold/a/b/c, /a /b"), ["@Bold/a/b/c", "/a", "/b"])
        XCTAssertEqual(runs("@Bold/a/b @Regular/a/c"), ["@Bold/a/b", "@Regular/a/c"])
        XCTAssertEqual(runs("@Bold/a/b@Bold/c"), ["@Bold/a/b"], "a master needs a word of its own")
        XCTAssertEqual(runs("/a./b"), ["/a", "/b"], "a full stop ends a run")
        XCTAssertEqual(runs("@Bold/a/1/b"), ["@Bold/a/b"], "a name that can't be one doesn't end it")
        let run = GlyphMentions.runs(in: "See @Bold/a/b").first
        XCTAssertEqual(run?.master?.range, NSRange(location: 4, length: 5))
        XCTAssertEqual(run?.mentions.map(\.range), [NSRange(location: 9, length: 2), NSRange(location: 11, length: 2)])
    }

    func testRelation() {
        let components: [String: [String]] = [
            "adieresis": ["a", "dieresiscomb"],
            "aacute.sc": ["a.sc", "acutecomb.sc"],
            "odieresis": ["o", "dieresiscomb"],
        ]
        let lookup: (String) -> [String] = { components[$0] ?? [] }
        XCTAssertTrue(GlyphRelation.name("a", relatesTo: "a", components: lookup))
        XCTAssertTrue(GlyphRelation.name("a.ss01", relatesTo: "a", components: lookup))
        XCTAssertTrue(GlyphRelation.name("adieresis", relatesTo: "a", components: lookup))
        XCTAssertTrue(GlyphRelation.name("aacute.sc", relatesTo: "a", components: lookup))
        XCTAssertFalse(GlyphRelation.name("odieresis", relatesTo: "a", components: lookup))
        XCTAssertFalse(GlyphRelation.name("ae", relatesTo: "a", components: lookup))
        XCTAssertTrue(GlyphRelation.name("odieresis", relatesTo: "dieresiscomb", components: lookup))
    }
}
