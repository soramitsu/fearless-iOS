import XCTest
import UIKit
import UniformTypeIdentifiers
@testable import fearless

final class AccountImportDocumentContractTests: XCTestCase {
    func testSelectedUtf8DocumentIsPassedToKeystoreMetadataParser() throws {
        let fixture = AccountImportContractFixture()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("public-fixture.json")
        let json = "{\"fixture\":\"public test data\"}"
        try Data(json.utf8).write(to: url)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json])
        fixture.presenter.documentPicker(picker, didPickDocumentAt: url)
        XCTAssertEqual(fixture.interactor.keystoreTexts, [json])
        XCTAssertTrue(fixture.wireframe.sheets.isEmpty)
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
    }

    func testNonUtf8DocumentShowsErrorWithoutInvokingParser() throws {
        let fixture = AccountImportContractFixture()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("invalid.json")
        try Data([0xFF, 0xFE, 0xFD]).write(to: url)
        fixture.presenter.documentPicker(
            UIDocumentPickerViewController(forOpeningContentTypes: [.json]),
            didPickDocumentAt: url
        )
        XCTAssertTrue(fixture.interactor.keystoreTexts.isEmpty)
        XCTAssertEqual(fixture.wireframe.sheets.count, 1)
        XCTAssertEqual(fixture.wireframe.sheets.first?.actions.count, 1)
    }

    func testMissingDocumentShowsErrorAndPreservesExistingInput() {
        let fixture = AccountImportContractFixture()
        fixture.fill()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("missing.json")
        fixture.presenter.documentPicker(
            UIDocumentPickerViewController(forOpeningContentTypes: [.json]),
            didPickDocumentAt: url
        )
        XCTAssertTrue(fixture.interactor.keystoreTexts.isEmpty)
        XCTAssertEqual(fixture.wireframe.sheets.count, 1)
        XCTAssertEqual(fixture.presenter.sourceViewModel?.inputHandler.value, accountImportContractPhrase)
    }
}
