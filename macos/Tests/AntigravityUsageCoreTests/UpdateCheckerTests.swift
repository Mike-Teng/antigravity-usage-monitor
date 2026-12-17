import Foundation
import XCTest
@testable import AntigravityUsageCore

final class UpdateCheckerTests: XCTestCase {
    func testIsNewerVersionComparisons() {
        XCTAssertTrue(UpdateChecker.isNewerVersion("v2.2.0", than: "2.1.0"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("2.2.0", than: "v2.1.0"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("2.10.0", than: "2.2.0"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("2.2", than: "2.1.0"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("2.1.1", than: "2.1"))
        XCTAssertTrue(UpdateChecker.isNewerVersion("V3.0", than: "v2.9.9"))
        XCTAssertTrue(UpdateChecker.isNewerVersion(" 2.1.1 ", than: "2.1.0"))
    }

    func testIsNewerVersionEqualAndOlderReturnFalse() {
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.1.0", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("v2.1.0", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.1", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.1.0", than: "2.1"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.0.9", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("1.9.9", than: "2.0.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.2.0", than: "2.10.0"))
    }

    func testIsNewerVersionMalformedReturnFalse() {
        XCTAssertFalse(UpdateChecker.isNewerVersion("", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.2.0", than: ""))
        XCTAssertFalse(UpdateChecker.isNewerVersion("v", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("abc", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.x.0", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2..1", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion(".2.2", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.2.", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("-2.2.0", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.2.0-beta.1", than: "2.1.0"))
        XCTAssertFalse(UpdateChecker.isNewerVersion("2.2.0", than: "not-a-version"))
    }

    func testParseReleaseResponse() {
        let newerJSON = """
        {
          "tag_name": "v2.2.0",
          "html_url": "https://github.com/Mike-Teng/antigravity-usage-monitor/releases/tag/v2.2.0",
          "draft": false,
          "prerelease": false
        }
        """
        let update = UpdateChecker.parseReleaseResponse(
            data: Data(newerJSON.utf8),
            currentVersion: "2.1.0"
        )
        XCTAssertEqual(
            update,
            ReleaseUpdate(
                version: "2.2.0",
                url: URL(string: "https://github.com/Mike-Teng/antigravity-usage-monitor/releases/tag/v2.2.0")!
            )
        )

        // Same version returns nil
        XCTAssertNil(
            UpdateChecker.parseReleaseResponse(
                data: Data(newerJSON.utf8),
                currentVersion: "2.2.0"
            )
        )

        // Prerelease returns nil
        let prereleaseJSON = """
        {
          "tag_name": "v2.3.0",
          "html_url": "https://github.com/Mike-Teng/antigravity-usage-monitor/releases/tag/v2.3.0",
          "draft": false,
          "prerelease": true
        }
        """
        XCTAssertNil(
            UpdateChecker.parseReleaseResponse(
                data: Data(prereleaseJSON.utf8),
                currentVersion: "2.1.0"
            )
        )

        // Non-HTTPS URL returns nil
        let insecureJSON = """
        {
          "tag_name": "v2.3.0",
          "html_url": "http://example.com/release"
        }
        """
        XCTAssertNil(
            UpdateChecker.parseReleaseResponse(
                data: Data(insecureJSON.utf8),
                currentVersion: "2.1.0"
            )
        )

        // Malformed JSON returns nil
        XCTAssertNil(
            UpdateChecker.parseReleaseResponse(
                data: Data("not-json".utf8),
                currentVersion: "2.1.0"
            )
        )
    }
}
