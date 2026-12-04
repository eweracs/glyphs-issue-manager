import XCTest
@testable import IssueCore

final class GlyphCollectionTests: XCTestCase {

    private func written(_ text: String) -> [String] {
        GlyphCollection.mentions(in: text).compactMap(\.collection.written)
    }

    func testTags() {
        XCTAssertEqual(written("Check tag:wip and tag:needs-review."), ["tag:wip", "tag:needs-review"], "without the full stop")
        XCTAssertEqual(written("(tag:überarbeiten) **tag:wip**"), ["tag:überarbeiten", "tag:wip"])
        XCTAssertEqual(written("Tag:WIP"), ["tag:WIP"], "the key in any case")
        XCTAssertEqual(written("hashtag:wip, https://x.com/tag:wip, `tag:wip`, tag:, tag:-"), [], "not words of their own, or empty")
        XCTAssertEqual(written("tag:wip/a"), ["tag:wip"])
        let mention = GlyphCollection.mentions(in: "See tag:wip.").first
        XCTAssertEqual(mention?.range, NSRange(location: 4, length: 7))
        XCTAssertEqual(mention?.collection, .tag("wip"))
    }

    func testTagsMatchAsMastersDo() {
        XCTAssertTrue(GlyphCollection.tag("needs-review", matches: "Needs Review"))
        XCTAssertTrue(GlyphCollection.tag("WIP", matches: "wip"))
        XCTAssertFalse(GlyphCollection.tag("wip", matches: "wipe"))
        XCTAssertEqual(GlyphCollection.tag("Needs Review").written, "tag:Needs-Review")
        XCTAssertNil(GlyphCollection.tag("★").written)
    }

    func testColors() {
        XCTAssertEqual(written("color:red color:Light-Green color:lightblue"), ["color:red", "color:light-green", "color:light-blue"])
        XCTAssertEqual(written("color:green color:cyan color:blue color:violet color:rose color:black"),
                       ["color:light-green", "color:light-blue", "color:dark-blue", "color:purple", "color:magenta", "color:charcoal"],
                       "Glyphs' API names")
        XCTAssertEqual(written("color:0 color:11 color:12"), ["color:red", "color:charcoal"], "indices")
        XCTAssertEqual(written("color:custom"), ["color:custom"])
        XCTAssertEqual(written("colour:red Colour:light-grey colour:custom"), ["color:red", "color:light-gray", "color:custom"], "British spelling")
        XCTAssertEqual(written("color:teal, color: red"), [], "no such label, or not right after the key")
        XCTAssertEqual(GlyphCollection.LabelColor.allCases.map(\.rawValue), Array(0...11), "Glyphs' order")
        XCTAssertEqual(GlyphCollection.LabelColor.lightGray.name, "Light Gray")
    }

    func testLinksRoundTrip() throws {
        let links: [GlyphLink] = [
            .glyph("a.ss01", master: "ABC-123", run: ["H", "a.ss01", "H"]),
            .glyph("a", master: nil, run: []),
            .run(["n", "o", "n"], master: "ABC-123"),
            .run(["T", "o"], master: nil),
            .collection(.tag("needs review")),
            .collection(.color(.lightGreen)),
            .collection(.customColor),
        ]
        for link in links {
            let url = try XCTUnwrap(link.url, "\(link)")
            XCTAssertEqual(url.scheme, GlyphLink.scheme)
            XCTAssertEqual(GlyphLink(url: url), link, url.absoluteString)
        }
        XCTAssertNil(GlyphLink(url: URL(string: "https://github.com")!))
        XCTAssertNil(GlyphLink(url: URL(string: "glyphs-issue-glyph:run")!), "a run of nothing")
    }
}
