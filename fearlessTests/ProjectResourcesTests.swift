import CryptoKit
import XCTest
@testable import fearless

/// Guards the IOSUX-0 project scaffolding: resources land in the right bundle under the names the
/// later packages look them up by, and test fixtures never ship in the app.
final class ProjectResourcesTests: XCTestCase {
    private let testFixtureFolders = [
        "Registry",
        "LegacyVisibility",
        "HistoricalStoreModels",
        "ReleaseFixtures",
        "UpgradeFixtures"
    ]

    func testCanonicalGroupsResourceIsBundled() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "canonical-asset-groups.v1", withExtension: "json"))
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let catalog = try XCTUnwrap(object as? [String: Any])

        XCTAssertEqual(catalog["format"] as? String, "fearless.canonical-asset-groups")
        XCTAssertEqual(catalog["version"] as? Int, 1)
        XCTAssertNotNil(catalog["groups"] as? [Any])
    }

    func testHistoricalStoreModelsFolderIsBundledUnderItsLookupName() throws {
        // Historical store models are resolved with `subdirectory: "HistoricalStoreModels"`.
        let resources = try XCTUnwrap(Bundle.main.resourceURL)

        XCTAssertTrue(isDirectory(resources.appendingPathComponent("HistoricalStoreModels")))
    }

    func testRegistrySnapshotFixtureIsBundledByteForByte() throws {
        let url = try XCTUnwrap(Bundle(for: ProjectResourcesTests.self).url(
            forResource: "chains_v13_20261009", withExtension: "json", subdirectory: "Registry"
        ))

        XCTAssertEqual(
            SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined(),
            "fa6f0e23cd87dfb3e5536980591dd22ae30e49bf59d04dc2a0b31fc53237ea66"
        )
    }

    func testFixtureFoldersAreBundledInTestTarget() throws {
        let resources = try XCTUnwrap(Bundle(for: ProjectResourcesTests.self).resourceURL)

        for folder in testFixtureFolders {
            XCTAssertTrue(isDirectory(resources.appendingPathComponent(folder)), folder)
        }
    }

    func testFixtureFoldersDoNotShipInApp() throws {
        let resources = try XCTUnwrap(Bundle.main.resourceURL)

        for folder in testFixtureFolders where folder != "HistoricalStoreModels" {
            XCTAssertFalse(isDirectory(resources.appendingPathComponent(folder)), folder)
        }
        XCTAssertNil(Bundle.main.url(forResource: "chains_v13_20261009", withExtension: "json"))
        XCTAssertNil(Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "HistoricalStoreModels"))
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
