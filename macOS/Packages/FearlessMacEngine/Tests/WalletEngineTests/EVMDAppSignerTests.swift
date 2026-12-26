import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class EVMDAppSignerTests: XCTestCase {
    // Generated and recovered independently with ethers 6.17 Wallet.signMessage and verifyMessage.
    private let address = "0x9d8A62f656a8d1615C1294fd71e9CFb3E4855A4F"
    private let message = "0x5369676e20696e20746f206578616d706c652e6f72670a4e6f6e63653a20636166c3a920f09fa68a"
    private let signature = "0xfb88bf172cc2cca63467ef31c33ad10e4d42e8219ac9b5b062be75be87cbf61932584099efe5d7f42283e91a733d4cdd70301f619f4de6f3025a6ccae78afbe21c"

    func testReviewAndSignPersonalMessageWithVaultApproval() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = WalletEngineConfiguration(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: .shared)
        let services = WalletEngineFactory.makeLiveServices(configuration: config)
        let signer = try XCTUnwrap(services.evmDApps)
        let password = "Example-Test-Account-2026"
        try await services.vault.initialize(password: password)
        let wallet = try await services.wallets.addWallet(name: "EIP-155 fixture", source: .seed(hex: String(repeating: "46", count: 32), ecosystem: .evm, options: .standard))
        XCTAssertEqual(try signer.review(message: message), "Sign in to example.org\nNonce: café 🦊")
        let signed = try await signer.sign(message: message, address: address.lowercased(), walletID: wallet.id, approval: .password(password))
        XCTAssertEqual(signed, signature)

        let otherAddress = "0x" + String(repeating: "35", count: 20)
        do {
            _ = try await signer.sign(message: message, address: otherAddress, walletID: wallet.id, approval: .password(password))
            XCTFail("Signed for another website account")
        } catch { guard case WalletError.transferRejected = error else { throw error } }
        do {
            _ = try await signer.sign(message: message, address: address, walletID: wallet.id, approval: .password("wrong"))
            XCTFail("Signed without fresh approval")
        } catch { XCTAssertEqual(error as? WalletError, .wrongPassword) }
        let watch = try await services.wallets.addWallet(name: "Watch", source: .watchOnly(substrateAddress: nil, evmAddress: otherAddress))
        do {
            _ = try await signer.sign(message: message, address: otherAddress, walletID: watch.id, approval: .password(password))
            XCTFail("Signed with a watch-only wallet")
        } catch { XCTAssertEqual(error as? WalletError, .watchOnly) }
        await services.vault.lock()
        do {
            _ = try await signer.sign(message: message, address: address, walletID: wallet.id, approval: .password(password))
            XCTFail("Signed while locked")
        } catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }
    }

    func testReviewOnlyAcceptsVisibleTextWithCompleteHexBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = WalletEngineConfiguration(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: .shared)
        let signer = try XCTUnwrap(WalletEngineFactory.makeLiveServices(configuration: config).evmDApps)
        let invalid = ["", "41", "0x", "0x4", "0x41g0", "0xff", "0x00", "0x410042", "0x200a", "0x41e280ae42", "0xefbbbf41", "0x" + String(repeating: "61", count: 4097)]
        for value in invalid {
            XCTAssertThrowsError(try signer.review(message: value))
        }
        XCTAssertEqual(try signer.review(message: "0xC3A941"), "éA")
        XCTAssertEqual(try signer.review(message: "0x65CC8141").utf8.map { $0 }, [0x65, 0xcc, 0x81, 0x41])
    }
}
