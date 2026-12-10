import XCTest
@testable import BazucaUpdate

/// Reading GitHub's releases/latest answer and deciding whether it is newer.
final class UpdaterTests: XCTestCase {
    func testNewerVersions() {
        XCTAssertTrue(Updater.isVersion("1.3", newerThan: "1.2"))
        XCTAssertTrue(Updater.isVersion("1.10", newerThan: "1.9"))
        XCTAssertTrue(Updater.isVersion("2.0", newerThan: "1.12.4"))
        XCTAssertTrue(Updater.isVersion("1.3.1", newerThan: "1.3"))
        XCTAssertFalse(Updater.isVersion("1.3", newerThan: "1.3.0"))
        XCTAssertFalse(Updater.isVersion("1.2", newerThan: "1.3"))
        XCTAssertFalse(Updater.isVersion("1.3", newerThan: "1.3"))
    }

    func testParsesRelease() throws {
        let json = """
        {"tag_name": "v1.3", "html_url": "https://github.com/BazucaSoft/bazuca-transfer/releases/tag/v1.3",
         "assets": [{"name": "Other.zip", "size": 1, "browser_download_url": "https://example.com/Other.zip"},
                    {"name": "Bazuca-Transfer.zip", "size": 5494496,
                     "browser_download_url": "https://github.com/BazucaSoft/bazuca-transfer/releases/download/v1.3/Bazuca-Transfer.zip"}]}
        """
        let release = try Updater.parseRelease(Data(json.utf8), assetName: "Bazuca-Transfer.zip")
        XCTAssertEqual(release.version, "1.3")
        XCTAssertEqual(release.zipSize, 5494496)
        XCTAssertEqual(release.zipURL.lastPathComponent, "Bazuca-Transfer.zip")
        XCTAssertEqual(release.notesURL.lastPathComponent, "v1.3")
    }

    func testReleaseWithoutTheZip() {
        let json = #"{"tag_name": "v1.3", "html_url": "https://github.com/x/y", "assets": []}"#
        XCTAssertThrowsError(try Updater.parseRelease(Data(json.utf8), assetName: "Bazuca-Transfer.zip"))
    }
}
