import XCTest
@testable import OpenContextsCore

final class SwitchrailIssuesTests: XCTestCase {
    func testNewIssueAlwaysTargetsThisFork() async throws {
        let enabled = try await SwitchrailIssues.isEnabled { url, _ in
            XCTAssertEqual(url.absoluteString, "https://api.github.com/repos/dpinney/Switchrail")
            return Data(#"{"full_name":"dpinney/Switchrail","has_issues":true,"html_url":"https://example.org"}"#.utf8)
        }
        XCTAssertTrue(enabled)
        XCTAssertEqual(SwitchrailIssues.newIssue.absoluteString, "https://github.com/dpinney/Switchrail/issues/new")
        XCTAssertEqual(SwitchrailIssues.project.absoluteString, "https://github.com/dpinney/Switchrail")
    }

    func testDisabledOrDifferentTrackerStaysClosed() async throws {
        for response in [
            #"{"full_name":"dpinney/Switchrail","has_issues":false,"parent":{"has_issues":true}}"#,
            #"{"full_name":"elsewhere/project","has_issues":true}"#
        ] {
            let enabled = try await SwitchrailIssues.isEnabled { _, _ in Data(response.utf8) }
            XCTAssertFalse(enabled)
        }
    }

    func testUnknownStatusIsDifferentFromDisabled() async {
        do {
            _ = try await SwitchrailIssues.isEnabled { _, _ in Data("{}".utf8) }
            XCTFail("Incomplete metadata cannot determine whether Issues is enabled")
        } catch is DecodingError { }
        catch { XCTFail("Unexpected error: \(error)") }
    }
}
