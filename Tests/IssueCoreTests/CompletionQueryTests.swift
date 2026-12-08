import XCTest
@testable import IssueCore

final class CompletionQueryTests: XCTestCase {

    /// The query at the end of `text`, as trigger and typed text.
    private func query(_ text: String) -> String? {
        CompletionQuery.at((text as NSString).length, in: text).map { String($0.trigger.rawValue) + $0.text }
    }

    func testPeople() {
        XCTAssertEqual(query("Thanks @"), "@")
        XCTAssertEqual(query("Thanks @lina-s"), "@lina-s")
        XCTAssertEqual(query("(@mk"), "@mk")
        XCTAssertNil(query("mail type@acme"), "an e-mail address")
        XCTAssertNil(query("Thanks @lina-s "), "after the word")
    }

    func testIssues() {
        XCTAssertEqual(query("Same as #"), "#")
        XCTAssertEqual(query("Same as #12"), "#12")
        XCTAssertEqual(query("#kern"), "#kern")
        XCTAssertNil(query("C#"), "inside a word")
        XCTAssertNil(query("##"), "a heading")
    }

    func testGlyphs() {
        XCTAssertEqual(query("/adie"), "/adie")
        XCTAssertEqual(query("Too wide: /"), "/")
        XCTAssertEqual(query("/T/o"), "/o", "in a run of slash names")
        XCTAssertEqual(query("/a.ss0"), "/a.ss0")
        XCTAssertNil(query("and/or"), "a word")
        XCTAssertNil(query("https://github.com/acme"), "a path")
        XCTAssertEqual(query("/*.subs/a"), "/a", "after a pattern in the run")
        XCTAssertEqual(query("@Bold/*.sc/T"), "/T")
        XCTAssertNil(query("/*.su"), "a pattern")
        XCTAssertNil(query("/a*"), "a pattern")
    }

    func testGlyphsInAMaster() {
        func master(_ text: String) -> String? {
            CompletionQuery.at((text as NSString).length, in: text)?.master
        }
        XCTAssertEqual(query("@Bold/"), "/")
        XCTAssertEqual(master("@Bold/"), "Bold")
        XCTAssertEqual(query("See @Bold-Italic/T/o"), "/o")
        XCTAssertEqual(master("See @Bold-Italic/T/o"), "Bold-Italic")
        XCTAssertEqual(master("(@Médium/a"), "Médium")
        XCTAssertNil(master("/T/o"))
        XCTAssertNil(query("mail lina@Bold/a"), "an e-mail address")
        XCTAssertEqual(query("@Bol"), "@Bol", "a person or a master")
    }

    func testRangeIsTriggerAndText() {
        let text = "See /T/o and @li"
        let found = CompletionQuery.at((text as NSString).length, in: text)
        XCTAssertEqual(found?.range, NSRange(location: 13, length: 3))
        XCTAssertEqual(found?.trigger, .person)
    }

    func testOnlyAtTheEndOfAWord() {
        let text = "@lina-s is on it"
        XCTAssertNil(CompletionQuery.at(3, in: text), "the caret inside the name")
        XCTAssertEqual(CompletionQuery.at(7, in: text)?.text, "lina-s")
    }

    func testTagsAndColors() {
        XCTAssertEqual(query("Spacing tag:"), "tag:")
        XCTAssertEqual(query("Spacing tag:wi"), "tag:wi")
        XCTAssertEqual(query("Tag:Needs-rev"), "tag:Needs-rev", "in any case")
        XCTAssertEqual(query("(tag:überarb"), "tag:überarb", "letters of any script")
        XCTAssertEqual(query("See color:light-g"), "color:light-g")
        XCTAssertEqual(query("**color:"), "color:", "after emphasis")
        XCTAssertEqual(query("See colour:light-g"), "colour:light-g", "British spelling")
        XCTAssertNil(query("hashtag:wip"), "inside a word")
        XCTAssertNil(query("https://example.com/tag:wip"), "in a path")
        XCTAssertNil(query("tag:wip "), "after the word")
        XCTAssertNil(query("label:wip"))
        let found = CompletionQuery.at(13, in: "Spacing tag:w")
        XCTAssertEqual(found?.trigger, .tag)
        XCTAssertEqual(found?.range, NSRange(location: 8, length: 5), "what a suggestion replaces")
    }
}
