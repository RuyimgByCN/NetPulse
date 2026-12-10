import XCTest
@testable import NetPulseShared

final class UpdateCheckerTests: XCTestCase {
    func testNormalizeVersion() {
        XCTAssertEqual(UpdateChecker.normalizeVersion("v1.2.0"), "1.2.0")
        XCTAssertEqual(UpdateChecker.normalizeVersion("V1.2.3 "), "1.2.3")
        XCTAssertEqual(UpdateChecker.normalizeVersion(" 2.0.0 "), "2.0.0")
    }

    func testCompareVersions() {
        XCTAssertEqual(UpdateChecker.compareVersions("1.2.0", "v1.2.0"), .orderedSame)
        XCTAssertEqual(UpdateChecker.compareVersions("1.2", "1.2.0"), .orderedSame)

        XCTAssertEqual(UpdateChecker.compareVersions("1.10.0", "1.2.0"), .orderedDescending)
        XCTAssertEqual(UpdateChecker.compareVersions("1.2.1", "1.2.0"), .orderedDescending)
        XCTAssertEqual(UpdateChecker.compareVersions("2.0.0", "1.9.9"), .orderedDescending)

        XCTAssertEqual(UpdateChecker.compareVersions("1.2.0", "1.2.1"), .orderedAscending)
        XCTAssertEqual(UpdateChecker.compareVersions("1.2.0", "1.2.0-beta.1"), .orderedDescending)
        XCTAssertEqual(UpdateChecker.compareVersions("1.2.0-beta.1", "1.2.0"), .orderedAscending)
        XCTAssertEqual(UpdateChecker.compareVersions("1.2.0-beta.2", "1.2.0-beta.1"), .orderedDescending)
    }

    func testParseLatestReleaseValidPayload() throws {
        let longBody = String(repeating: "a", count: 700)
        let json = """
        {
          "tag_name": "v1.3.0",
          "html_url": "https://github.com/RuyimgByCN/NetPulse/releases/tag/v1.3.0",
          "body": "  \(longBody)  "
        }
        """.data(using: .utf8)!

        let info = try UpdateChecker.parseLatestRelease(data: json)
        XCTAssertEqual(info.tagName, "v1.3.0")
        XCTAssertEqual(info.version, "1.3.0")
        XCTAssertEqual(info.htmlURL.absoluteString, "https://github.com/RuyimgByCN/NetPulse/releases/tag/v1.3.0")
        XCTAssertTrue(info.releaseNotes.hasSuffix("…"))
        XCTAssertEqual(info.releaseNotes.count, 601)
    }

    func testParseLatestReleaseFallbackURLAndMissingTag() throws {
        let partialJSON = """
        {
          "tag_name": "v1.2.1",
          "body": "Bug fixes"
        }
        """.data(using: .utf8)!
        let info = try UpdateChecker.parseLatestRelease(data: partialJSON)
        XCTAssertEqual(info.version, "1.2.1")
        XCTAssertEqual(info.htmlURL, UpdateChecker.releasesLatestPageURL)
        XCTAssertEqual(info.releaseNotes, "Bug fixes")

        let missingTagJSON = """
        {
          "html_url": "https://github.com/RuyimgByCN/NetPulse/releases"
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try UpdateChecker.parseLatestRelease(data: missingTagJSON))
    }
}
