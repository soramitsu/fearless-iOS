import Foundation
import IrohaCrypto
import XCTest

final class SR25519SignerTests: XCTestCase {
    private let message = Data("SR25519 signer boundary".utf8)

    func testValidWalletKeySignsAndVerifies() throws {
        let keypair = try SNKeyFactory().createKeypair(fromSeed: Data((0 ..< 32).map(UInt8.init)))
        let signature = try SNSigner(keypair: keypair).sign(message)

        XCTAssertEqual(signature.rawData().count, 64)
        XCTAssertTrue(SNSignatureVerifier().verify(
            signature,
            forOriginalData: message,
            using: keypair.publicKey()
        ))
    }

    func testMalformedSecretIsRefusedBeforeSigning() {
        // The checked signer also refuses it; signer_boundary.m covers that path.
        XCTAssertThrowsError(try SNPrivateKey(rawData: Data(repeating: 0xff, count: 64))) { error in
            XCTAssertEqual((error as NSError).domain, "SNPrivateKey")
            XCTAssertEqual((error as NSError).code, Int(IRCryptoKeyError.invalidRawData.rawValue))
        }
    }

    func testMalformedEd25519SecretIsRefused() throws {
        XCTAssertThrowsError(try SNPrivateKey(fromEd25519: Data(repeating: 0xff, count: 64))) { error in
            XCTAssertEqual((error as NSError).domain, "SNPrivateKey")
            XCTAssertEqual((error as NSError).code, Int(IRCryptoKeyError.invalidRawData.rawValue))
        }

        let keypair = try SNKeyFactory().createKeypair(fromSeed: Data((0 ..< 32).map(UInt8.init)))
        let ed25519 = keypair.privateKey().toEd25519Data()
        XCTAssertEqual(try SNPrivateKey(fromEd25519: ed25519).rawData(), keypair.privateKey().rawData())
    }

    func testDerivationRefusesInvalidParentKeys() throws {
        let factory = SNKeyFactory()
        let keypair = try factory.createKeypair(fromSeed: Data((0 ..< 32).map(UInt8.init)))
        let invalidPublic = try SNPublicKey(rawData: Data(repeating: 0xff, count: 32))
        let parent = SNKeypair(privateKey: keypair.privateKey(), publicKey: invalidPublic)
        let chaincode = Data(repeating: 1, count: 32)

        for derive in [factory.createKeypairHard, factory.createKeypairSoft] {
            XCTAssertThrowsError(try derive(parent, chaincode)) { error in
                XCTAssertEqual((error as NSError).domain, "SNKeyFactory")
                XCTAssertEqual((error as NSError).code, Int(SNKeyFactoryError.invalidKeypair.rawValue))
            }
        }
        XCTAssertThrowsError(try factory.createPublicKeySoft(invalidPublic, chaincode: chaincode)) { error in
            XCTAssertEqual((error as NSError).domain, "SNKeyFactory")
            XCTAssertEqual((error as NSError).code, Int(SNKeyFactoryError.invalidPublicKey.rawValue))
        }
        XCTAssertEqual(
            try factory.createPublicKeySoft(keypair.publicKey(), chaincode: chaincode).rawData(),
            try factory.createKeypairSoft(keypair, chaincode: chaincode).publicKey().rawData()
        )
    }

    func testMalformedPublicReturnsErrorWithoutAborting() throws {
        let keypair = try SNKeyFactory().createKeypair(fromSeed: Data((0 ..< 32).map(UInt8.init)))
        let invalidPublic = try SNPublicKey(rawData: Data(repeating: 0xff, count: 32))
        let signer = SNSigner(keypair: SNKeypair(
            privateKey: keypair.privateKey(),
            publicKey: invalidPublic
        ))

        XCTAssertThrowsError(try signer.sign(message)) { error in
            XCTAssertEqual((error as NSError).domain, "SNSigner")
            XCTAssertEqual((error as NSError).code, 3)
        }
    }
}
