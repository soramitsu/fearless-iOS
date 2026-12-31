import SSFCloudStorage
import XCTest
@testable import fearless

@MainActor
final class BackupCreateReadbackTests: XCTestCase {
    func testReadbackRejectsChangedWalletAddress() async throws {
        try await reject { $0.address = "another-wallet" }
    }

    func testReadbackRejectsChangedWalletName() async throws {
        try await reject { $0.name = "another-name" }
    }

    func testReadbackRejectsChangedCryptoType() async throws {
        try await reject { $0.cryptoType = "ED25519" }
    }

    func testReadbackRejectsChangedSubstratePath() async throws {
        try await reject { $0.substrateDerivationPath = "//replacement" }
    }

    func testReadbackRejectsChangedEthereumPath() async throws {
        try await reject(option: .mnemonic) { $0.ethDerivationPath = "m/44'/60'/0'/0/99" }
    }

    func testReadbackRejectsChangedDeclaredBackupType() async throws {
        try await reject { $0.backupAccountType = [.json] }
    }

    func testReadbackRejectsChangedMnemonic() async throws {
        try await reject(option: .mnemonic) { $0.passphrase = "different public fixture words" }
    }

    func testReadbackRejectsChangedSubstrateJson() async throws {
        try await reject(option: .keystore) { $0.json?.substrateJson = "changed-substrate-json" }
    }

    func testReadbackRejectsChangedEthereumJson() async throws {
        try await reject(option: .keystore) { $0.json?.ethJson = "changed-ethereum-json" }
    }

    func testReadbackRejectsChangedSubstrateSeed() async throws {
        try await reject { $0.encryptedSeed?.substrateSeed = "0xchanged-substrate" }
    }

    func testReadbackRejectsChangedEthereumSeed() async throws {
        try await reject { $0.encryptedSeed?.ethSeed = "0xchanged-ethereum" }
    }

    private func reject(
        option: ExportOption = .seed, mutate: @escaping (inout OpenBackupAccount) -> Void
    ) async throws {
        let fixture = try BackupCreateFixture(mnemonic: option == .mnemonic)
        defer { fixture.cleanup() }
        fixture.cloud.changeReadback = mutate
        try fixture.start(option)
        await fulfillment(of: [fixture.output.terminal], timeout: 3)
        XCTAssertEqual(fixture.cloud.calls.count, 1)
        XCTAssertEqual(fixture.output.completions, 0)
        XCTAssertTrue(fixture.repository.saved.isEmpty)
        let error = try XCTUnwrap(fixture.output.errors.first as? BackupCreatePasswordError)
        guard case .cloudBackupReadbackMismatch = error else {
            return XCTFail("Expected exact cloud readback mismatch")
        }
        XCTAssertTrue(fixture.output.mainThreadFlags.allSatisfy { $0 })
    }
}
