import CryptoKit
import XCTest
@testable import fearless

final class PasskeyBackupCredentialKeyWrapperTests: XCTestCase {
    private let prfSalt = Data(repeating: 0x33, count: 32)
    private let hkdfSalt = Data(repeating: 0x44, count: 32)
    private let nonce = Data(repeating: 0x55, count: 12)
    private let prfOutput = Data(repeating: 0x66, count: 32)
    private let backupKey = Data(repeating: 0x77, count: 32)
    private let wrapper = PasskeyBackupCredentialKeyWrapper()

    func testExactAndroidNodeContextHKDFAndCiphertextVector() throws {
        let context = try context()
        XCTAssertEqual(context.canonicalBytes().count, 183)
        XCTAssertEqual(
            hex(Data(SHA256.hash(data: context.canonicalBytes()))),
            "fb3b83f3cc2e134d91c004773a5f4fd8d9b7653ecb26f5271596d114ed604a92"
        )
        XCTAssertEqual(base64URL(context.canonicalBytes()), Vector.wrapperContext)
        let key = try wrapper.deriveKey(prfOutput: prfOutput, prfSalt: prfSalt, hkdfSalt: hkdfSalt, context: context)
        XCTAssertEqual(
            key.withUnsafeBytes { hex(Data($0)) },
            "fd80b464a8e58e49db052940c6281693d5bd87b7045da932d4fdbbee44dde233"
        )
        let aad = PasskeyBackupCredentialKeyWrapper.additionalAuthenticatedData(
            context: context, prfSalt: prfSalt, hkdfSalt: hkdfSalt
        )
        XCTAssertEqual(
            hex(Data(SHA256.hash(data: aad))),
            "d6021450f6cc27e7b645cc02ae299b176a34f59df120cb8809566df12a06100e"
        )
        let record = try fixedRecord()
        XCTAssertEqual(base64URL(record.ciphertextAndTag), Vector.ciphertextAndTag)
        XCTAssertEqual(try wrapper.unwrap(record: record, prfOutput: prfOutput, expectedContext: context), backupKey)
    }

    func testOpensFixedForeignVectorWithoutCallingLocalWrap() throws {
        let context = try context()
        let record = try PasskeyBackupCredentialKeyWrapperRecord(
            context: context, prfSalt: prfSalt, hkdfSalt: hkdfSalt, nonce: nonce,
            ciphertextAndTag: PasskeyBackupContract.decodeBase64URL(Vector.ciphertextAndTag)
        )
        XCTAssertEqual(try wrapper.unwrap(record: record, prfOutput: prfOutput, expectedContext: context), backupKey)
    }

    func testCanonicalWireMatchesAndroidHashAndDecodesWithExpectedContext() throws {
        let record = try fixedRecord()
        let encoded = wrapper.encodeRecord(record)
        XCTAssertEqual(encoded.count, 136)
        XCTAssertEqual(
            hex(Data(SHA256.hash(data: encoded))),
            "bdb20b73eaff40af14e544951eb0a15419fcba375a6555a5f916af3915225f2a"
        )
        XCTAssertEqual(base64URL(encoded), Vector.wrapper)
        let decoded = try wrapper.decodeRecord(encoded, expectedContext: record.context)
        XCTAssertEqual(wrapper.encodeRecord(decoded), encoded)
        XCTAssertEqual(
            try wrapper.unwrap(record: decoded, prfOutput: prfOutput, expectedContext: record.context),
            backupKey
        )
        let prefixed = Data([0]) + encoded
        XCTAssertEqual(
            wrapper.encodeRecord(try wrapper.decodeRecord(prefixed.dropFirst(), expectedContext: record.context)),
            encoded
        )
    }

    func testWireRejectsTruncationTrailingBytesVersionsAndContextSubstitution() throws {
        let record = try fixedRecord()
        let encoded = wrapper.encodeRecord(record)
        for length in 0 ..< encoded.count {
            XCTAssertThrowsError(try wrapper.decodeRecord(encoded.prefix(length), expectedContext: record.context))
            XCTAssertThrowsError(try wrapper.requireCanonicalRecord(encoded.prefix(length)))
        }
        XCTAssertThrowsError(try wrapper.decodeRecord(encoded + Data([0]), expectedContext: record.context))
        for index in 0 ..< 12 {
            var changed = encoded
            changed[index] ^= 1
            XCTAssertThrowsError(try wrapper.decodeRecord(changed, expectedContext: record.context))
            XCTAssertThrowsError(try wrapper.requireCanonicalRecord(changed))
        }
        // Salts, nonce and ciphertext are opaque to the layout check; the KEK and AAD reject them.
        for index in 12 ..< encoded.count {
            var changed = encoded
            changed[index] ^= 1
            let decoded = try wrapper.decodeRecord(changed, expectedContext: record.context)
            XCTAssertThrowsError(
                try wrapper.unwrap(record: decoded, prfOutput: prfOutput, expectedContext: record.context)
            )
        }
        // The record stores no context: a substituted one decodes and then cannot unwrap.
        let substituted = try context(epoch: 8)
        let decoded = try wrapper.decodeRecord(encoded, expectedContext: substituted)
        XCTAssertThrowsError(try wrapper.unwrap(record: decoded, prfOutput: prfOutput, expectedContext: substituted)) {
            XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .authenticationFailed)
        }
    }

    func testFPBKWRP1RecordIsRefused() throws {
        let legacy = try PasskeyBackupContract.decodeBase64URL(Vector.v1Wrapper)
        XCTAssertEqual(legacy.count, 344)
        XCTAssertThrowsError(try wrapper.requireCanonicalRecord(legacy))
        XCTAssertThrowsError(try wrapper.decodeRecord(legacy, expectedContext: context()))
    }

    func testWireDecodingDoesNotTreatCiphertextAsAuthenticatedBeforeUnwrap() throws {
        let record = try fixedRecord()
        var encoded = wrapper.encodeRecord(record)
        encoded[encoded.count - 1] ^= 1
        let decoded = try wrapper.decodeRecord(encoded, expectedContext: record.context)
        XCTAssertThrowsError(
            try wrapper
                .unwrap(record: decoded, prfOutput: prfOutput, expectedContext: record.context)
        ) {
            XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .authenticationFailed)
        }
    }

    func testRejectsEveryMismatchedExpectedContextField() throws {
        let record = try fixedRecord()
        let changed = try [
            context(owner: "owner:" + base64URL(Data(repeating: 0x12, count: 32))),
            context(credential: base64URL(Data(repeating: 0x23, count: 32))),
            context(epoch: 8), context(storageKey: "wallet-5678"), context(walletID: "wallet-002"),
            context(createdAt: 1_767_225_600_001)
        ]
        for expected in changed {
            XCTAssertThrowsError(try wrapper.unwrap(record: record, prfOutput: prfOutput, expectedContext: expected)) {
                XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .contextMismatch)
            }
        }
    }

    func testTamperedRecordContextFailsAuthenticationEvenWhenCallerAcceptsThatContext() throws {
        let original = try fixedRecord()
        let changed = try context(epoch: 8)
        let tampered = try PasskeyBackupCredentialKeyWrapperRecord(
            context: changed, prfSalt: original.prfSalt, hkdfSalt: original.hkdfSalt,
            nonce: original.nonce, ciphertextAndTag: original.ciphertextAndTag
        )
        XCTAssertThrowsError(try wrapper.unwrap(record: tampered, prfOutput: prfOutput, expectedContext: changed)) {
            XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .authenticationFailed)
        }
    }

    func testRejectsWrongPRFAndEveryTamperedCiphertextSaltNonceOrTagByte() throws {
        let record = try fixedRecord()
        XCTAssertThrowsError(try wrapper.unwrap(
            record: record, prfOutput: Data(repeating: 0x67, count: 32), expectedContext: record.context
        )) { XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .authenticationFailed) }
        for field in ["prfSalt", "hkdfSalt", "nonce", "ciphertextAndTag"] {
            let values = ["prfSalt": record.prfSalt, "hkdfSalt": record.hkdfSalt,
                          "nonce": record.nonce, "ciphertextAndTag": record.ciphertextAndTag]
            for index in try XCTUnwrap(values[field]).indices {
                var changed = values
                var bytes = try XCTUnwrap(changed[field])
                bytes[index] ^= 1
                changed[field] = bytes
                let tampered = try PasskeyBackupCredentialKeyWrapperRecord(
                    context: record.context, prfSalt: XCTUnwrap(changed["prfSalt"]),
                    hkdfSalt: XCTUnwrap(changed["hkdfSalt"]), nonce: XCTUnwrap(changed["nonce"]),
                    ciphertextAndTag: XCTUnwrap(changed["ciphertextAndTag"])
                )
                XCTAssertThrowsError(try wrapper.unwrap(
                    record: tampered, prfOutput: prfOutput, expectedContext: record.context
                )) { XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .authenticationFailed) }
            }
        }
    }

    func testWrapRejectsWrongSecretSaltAndNonceLengths() throws {
        for field in ["backupKey", "prfOutput", "prfSalt", "hkdfSalt", "nonce"] {
            for count in [0, 11, 13, 31, 33, 64] {
                var values = ["backupKey": backupKey, "prfOutput": prfOutput,
                              "prfSalt": prfSalt, "hkdfSalt": hkdfSalt, "nonce": nonce]
                values[field] = Data(repeating: 1, count: count)
                XCTAssertThrowsError(try wrapper.wrapWithParameters(
                    backupKey: XCTUnwrap(values["backupKey"]), prfOutput: XCTUnwrap(values["prfOutput"]),
                    prfSalt: XCTUnwrap(values["prfSalt"]), hkdfSalt: XCTUnwrap(values["hkdfSalt"]),
                    nonce: XCTUnwrap(values["nonce"]), context: context()
                )) { XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .invalidInputLength) }
            }
        }
    }

    func testRecordAndUnwrapRejectInvalidLengths() throws {
        let record = try fixedRecord()
        for field in ["prfSalt", "hkdfSalt", "nonce", "ciphertextAndTag"] {
            var values = ["prfSalt": prfSalt, "hkdfSalt": hkdfSalt,
                          "nonce": nonce, "ciphertextAndTag": record.ciphertextAndTag]
            values[field] = Data()
            XCTAssertThrowsError(try PasskeyBackupCredentialKeyWrapperRecord(
                context: context(), prfSalt: XCTUnwrap(values["prfSalt"]), hkdfSalt: XCTUnwrap(values["hkdfSalt"]),
                nonce: XCTUnwrap(values["nonce"]), ciphertextAndTag: XCTUnwrap(values["ciphertextAndTag"])
            )) { XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .invalidInputLength) }
        }
        XCTAssertThrowsError(try wrapper.unwrap(record: record, prfOutput: Data(), expectedContext: record.context)) {
            XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .invalidInputLength)
        }
    }

    func testCanonicalOwnerCredentialAndEpochValidation() throws {
        for owner in ["google:subject", "owner:", "owner:" + base64URL(Data(repeating: 1, count: 31)),
                      "owner:" + base64URL(Data(repeating: 1, count: 32)) + "="] {
            XCTAssertThrowsError(try context(owner: owner))
        }
        for credential in ["", "invalid+base64", "YQ==", "YR", base64URL(Data(repeating: 1, count: 385))] {
            XCTAssertThrowsError(try context(credential: credential))
        }
        XCTAssertThrowsError(try context(epoch: -1))
        XCTAssertNoThrow(try context(epoch: 0))
        XCTAssertNoThrow(try context(credential: base64URL(Data(repeating: 1, count: 384)), epoch: Int64.max))
        // A reader binds exactly what it was given: padded wallet values are refused, not trimmed.
        XCTAssertThrowsError(try context(storageKey: " wallet-1234"))
        XCTAssertThrowsError(try context(walletID: "wallet-001\n"))
    }

    func testProductionWrapUsesFreshSaltAndNonceAndCanBeOpened() throws {
        let context = try context()
        let firstSalt = try wrapper.newPrfSalt()
        let secondSalt = try wrapper.newPrfSalt()
        XCTAssertEqual(firstSalt.count, 32)
        XCTAssertNotEqual(firstSalt, secondSalt)
        let first = try wrapper.wrap(backupKey: backupKey, prfOutput: prfOutput, prfSalt: firstSalt, context: context)
        let second = try wrapper.wrap(backupKey: backupKey, prfOutput: prfOutput, prfSalt: firstSalt, context: context)
        XCTAssertNotEqual(first.hkdfSalt, second.hkdfSalt)
        XCTAssertNotEqual(first.nonce, second.nonce)
        XCTAssertNotEqual(first.ciphertextAndTag, second.ciphertextAndTag)
        XCTAssertEqual(try wrapper.unwrap(record: second, prfOutput: prfOutput, expectedContext: context), backupKey)
    }

    func testInjectedRandomnessHasExactLengthsAndFailureIsNotSubstituted() throws {
        var requested: [Int] = []
        let deterministic = PasskeyBackupCredentialKeyWrapper { count in
            requested.append(count)
            return Data(repeating: UInt8(requested.count), count: count)
        }
        _ = try deterministic.newPrfSalt()
        _ = try deterministic.wrap(backupKey: backupKey, prfOutput: prfOutput, prfSalt: prfSalt, context: context())
        XCTAssertEqual(requested, [32, 32, 12])
        let failed = PasskeyBackupCredentialKeyWrapper { _ in
            throw PasskeyBackupKeyWrapperError.randomGenerationFailed
        }
        XCTAssertThrowsError(try failed.newPrfSalt())
        XCTAssertThrowsError(
            try failed
                .wrap(backupKey: backupKey, prfOutput: prfOutput, prfSalt: prfSalt, context: context())
        )
        let short = PasskeyBackupCredentialKeyWrapper { _ in Data([1]) }
        XCTAssertThrowsError(try short.newPrfSalt())
        XCTAssertThrowsError(
            try short
                .wrap(backupKey: backupKey, prfOutput: prfOutput, prfSalt: prfSalt, context: context())
        )
        XCTAssertThrowsError(try PasskeyBackupCredentialKeyWrapper.secureRandomBytes(count: 0))
    }

    func testDescriptionsAreRedactedAndRecordContainsNoSecretFields() throws {
        let record = try fixedRecord()
        XCTAssertEqual(String(reflecting: record), "PasskeyBackupCredentialKeyWrapperRecord(<redacted>)")
        XCTAssertEqual(String(reflecting: record.context), "PasskeyBackupKeyWrapperContext(<redacted>)")
        XCTAssertEqual(
            Set(Mirror(reflecting: record).children.compactMap(\.label)),
            Set(["context", "prfSalt", "hkdfSalt", "nonce", "ciphertextAndTag"])
        )
        XCTAssertFalse(PasskeyBackupReleaseConfig.isPasskeyBackupEnabled)
    }

    func testImmutableGenerationMatchesAndroidCanonicalVectorAndDecrypts() throws {
        let generation = try fixedGeneration()
        let bytes = try PasskeyBackupGenerationV1Format.encode(generation)
        XCTAssertEqual(bytes.count, 527)
        XCTAssertEqual(
            PasskeyBackupGenerationV1Format.sha256(bytes),
            "ca21af5ce35bba33ed6b523dfafc0b9b5f28a04391727c037c3f25773066b36b"
        )
        XCTAssertEqual(base64URL(bytes), Vector.file)
        let decoded = try PasskeyBackupGenerationV1Format.decode(
            bytes, expectedContext: generation.context,
            expectedSha256: PasskeyBackupGenerationV1Format.sha256(bytes), expectedWallet: wallet()
        )
        XCTAssertEqual(try PasskeyBackupGenerationV1Format.encode(decoded), bytes)
        XCTAssertEqual(decoded.envelope, generation.envelope)
        let key = try wrapper.unwrap(
            record: XCTUnwrap(decoded.wrappers.first), prfOutput: prfOutput, expectedContext: context()
        )
        XCTAssertEqual(key, backupKey)
        XCTAssertEqual(
            try AESGCMPasskeyBackupEnvelopeCryptography().decrypt(
                decoded.envelope.encryptedPayload, metadata: decoded.envelope.metadata, key: key
            ),
            Data("cross-platform-passkey-backup".utf8)
        )
        XCTAssertEqual(String(reflecting: generation), "PasskeyBackupGenerationV1(<redacted>)")
        XCTAssertEqual(String(reflecting: generation.context), "PasskeyBackupGenerationV1.Context(<redacted>)")
        XCTAssertEqual(String(reflecting: generation.envelope), "PasskeyBackupGenerationEnvelope(<redacted>)")
        XCTAssertEqual(
            String(reflecting: generation.envelope.metadata), "PasskeyBackupGenerationEnvelopeMetadata(<redacted>)"
        )
    }

    func testGenerationBytesNameNoGoogleAccountStorageKeyOrWallet() throws {
        let longName = String(repeating: "é", count: 120) + "@example.com"
        let full = try PasskeyBackupGenerationV1(
            context: fixedGeneration().context, envelope: fixedGeneration().envelope,
            wrappers: (1 ... 32).map { index in
                try wrapper.wrapWithParameters(
                    backupKey: backupKey, prfOutput: prfOutput, prfSalt: prfSalt, hkdfSalt: hkdfSalt, nonce: nonce,
                    context: context(credential: base64URL(Data(repeating: UInt8(index), count: 32)))
                )
            }
        )
        for file in try [PasskeyBackupGenerationV1Format.encode(fixedGeneration()),
                         PasskeyBackupGenerationV1Format.encode(full)] {
            for secret in ["alice@example.com", longName, "wallet-1234", "wallet-001"] {
                XCTAssertNil(file.range(of: Data(secret.utf8)), secret)
            }
        }
        // The FPBKGEN1 file the old encoder wrote, byte for byte, held all three.
        let legacy = try PasskeyBackupContract.decodeBase64URL(Vector.v1File)
        for secret in ["alice@example.com", "wallet-1234", "wallet-001"] {
            XCTAssertNotNil(legacy.range(of: Data(secret.utf8)), secret)
        }
    }

    func testReadersWalletIsBoundByUnwrapAndDecryption() throws {
        let bytes = try PasskeyBackupContract.decodeBase64URL(Vector.file)
        let generation = try fixedGeneration()
        let digest = PasskeyBackupGenerationV1Format.sha256(bytes)
        for wrong in try [wallet(storageKey: "wallet-9999"), wallet(walletID: "wallet-009")] {
            // The bytes name no wallet, so a wrong one still parses; it cannot open the key or the envelope.
            let decoded = try PasskeyBackupGenerationV1Format.decode(
                bytes, expectedContext: generation.context, expectedSha256: digest, expectedWallet: wrong
            )
            XCTAssertEqual(try PasskeyBackupGenerationV1Format.encode(decoded), bytes)
            let record = try XCTUnwrap(decoded.wrappers.first)
            XCTAssertThrowsError(try wrapper.unwrap(record: record, prfOutput: prfOutput, expectedContext: record.context)) {
                XCTAssertEqual($0 as? PasskeyBackupKeyWrapperError, .authenticationFailed)
            }
            XCTAssertThrowsError(try AESGCMPasskeyBackupEnvelopeCryptography().decrypt(
                decoded.envelope.encryptedPayload, metadata: decoded.envelope.metadata, key: backupKey
            )) { XCTAssertEqual($0 as? PasskeyBackupError, .envelopeAuthenticationFailed) }
        }
    }

    func testFPBKGEN1FileIsRefused() throws {
        let legacy = try PasskeyBackupContract.decodeBase64URL(Vector.v1File)
        XCTAssertEqual(legacy.count, 785)
        let digest = PasskeyBackupGenerationV1Format.sha256(legacy)
        XCTAssertEqual(digest, "1c92b544dc25c687c202317d0e5747b5690a1056cf72e61d1dfab84c07c057a4")
        let context = try fixedGeneration().context
        XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.decode(
            legacy, expectedContext: context, expectedSha256: digest, expectedWallet: wallet()
        ))
        XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.requireCanonical(
            legacy, expectedContext: context, expectedSha256: digest
        ))
    }

    func testImmutableGenerationRejectsWrongHeadAndTamperedBytes() throws {
        let generation = try fixedGeneration()
        let bytes = try PasskeyBackupGenerationV1Format.encode(generation)
        let digest = PasskeyBackupGenerationV1Format.sha256(bytes)
        XCTAssertNoThrow(try PasskeyBackupGenerationV1Format.requireCanonical(
            bytes, expectedContext: generation.context, expectedSha256: digest
        ))
        XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.decode(
            bytes, expectedContext: generation.context, expectedSha256: String(repeating: "0", count: 64),
            expectedWallet: wallet()
        ))
        let changedContext = try PasskeyBackupGenerationV1.Context(
            ownerSubject: generation.context.ownerSubject,
            backupNamespace: generation.context.backupNamespace,
            generationId: "mZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZo",
            parentHeadRevision: generation.context.parentHeadRevision,
            parentHeadSha256: generation.context.parentHeadSha256,
            keyEpoch: generation.context.keyEpoch,
            storageAccountBinding: generation.context.storageAccountBinding
        )
        XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.decode(
            bytes, expectedContext: changedContext, expectedSha256: digest, expectedWallet: wallet()
        ))
        XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.requireCanonical(
            bytes, expectedContext: changedContext, expectedSha256: digest
        ))
        // Header, context, length fields, payload layout and record headers all reject a flipped bit.
        let recordStart = bytes.count - 136
        for position in [0, 8, 11, 12, 64, recordStart - 4, recordStart, recordStart + 11] {
            var changed = bytes
            changed[position] ^= 1
            let changedDigest = PasskeyBackupGenerationV1Format.sha256(changed)
            XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.decode(
                changed, expectedContext: generation.context, expectedSha256: changedDigest, expectedWallet: wallet()
            ), "\(position)")
            XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.requireCanonical(
                changed, expectedContext: generation.context, expectedSha256: changedDigest
            ), "\(position)")
        }
        for length in 0 ..< bytes.count {
            let truncated = bytes.prefix(length)
            let truncatedDigest = PasskeyBackupGenerationV1Format.sha256(truncated)
            XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.decode(
                truncated, expectedContext: generation.context, expectedSha256: truncatedDigest,
                expectedWallet: wallet()
            ))
            XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.requireCanonical(
                truncated, expectedContext: generation.context, expectedSha256: truncatedDigest
            ))
        }
        let trailing = bytes + Data([0])
        XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.decode(
            trailing, expectedContext: generation.context,
            expectedSha256: PasskeyBackupGenerationV1Format.sha256(trailing), expectedWallet: wallet()
        ))
        XCTAssertThrowsError(try PasskeyBackupGenerationV1Format.requireCanonical(
            trailing, expectedContext: generation.context,
            expectedSha256: PasskeyBackupGenerationV1Format.sha256(trailing)
        ))
    }

    private func fixedGeneration() throws -> PasskeyBackupGenerationV1 {
        let envelope = try PasskeyBackupGenerationEnvelope(
            metadata: metadata(),
            encryptedPayload: PasskeyBackupContract.decodeBase64URL(Vector.envelope)
        )
        let generationContext = try PasskeyBackupGenerationV1.Context(
            ownerSubject: "owner:ERERERERERERERERERERERERERERERERERERERERERE",
            backupNamespace: "backup:iIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIg",
            generationId: "mZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZk",
            parentHeadRevision: 6, parentHeadSha256: String(repeating: "a", count: 64),
            keyEpoch: 7,
            storageAccountBinding: "a5b6fab414ef8a7721025c657815ec11b8723cfdc62ec716623270b6caacb490"
        )
        return try PasskeyBackupGenerationV1(context: generationContext, envelope: envelope, wrappers: [fixedRecord()])
    }

    private func metadata(
        storageKey: String = "wallet-1234", walletID: String = "wallet-001", createdAt: Int64 = 1_767_225_600_000
    ) throws -> PasskeyBackupGenerationEnvelopeMetadata {
        try PasskeyBackupGenerationEnvelopeMetadata(storageKey: storageKey, walletId: walletID, createdAtMillis: createdAt)
    }

    private func wallet(
        storageKey: String = "wallet-1234", walletID: String = "wallet-001"
    ) throws -> PasskeyBackupExpectedWalletIdentity {
        try PasskeyBackupExpectedWalletIdentity(
            storageKey: storageKey, walletId: walletID, publicIdentitySha256: String(repeating: "b", count: 64)
        )
    }

    private func context(
        owner: String = "owner:ERERERERERERERERERERERERERERERERERERERERERE",
        credential: String = "IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI", epoch: Int64 = 7,
        storageKey: String = "wallet-1234", walletID: String = "wallet-001", createdAt: Int64 = 1_767_225_600_000
    ) throws -> PasskeyBackupKeyWrapperContext {
        try PasskeyBackupKeyWrapperContext(
            ownerSubject: owner, credentialId: credential, keyEpoch: epoch,
            envelopeMetadata: metadata(storageKey: storageKey, walletID: walletID, createdAt: createdAt)
        )
    }

    private func fixedRecord() throws -> PasskeyBackupCredentialKeyWrapperRecord {
        try wrapper.wrapWithParameters(
            backupKey: backupKey, prfOutput: prfOutput, prfSalt: prfSalt, hkdfSalt: hkdfSalt, nonce: nonce,
            context: context()
        )
    }

    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}

/// The shared FPBKGEN2 vector (passkey-generation-v2.json, written by an independent Node encoder
/// that first rebuilds the FPBKGEN1 vector byte for byte), and the FPBKGEN1 bytes it replaces.
private enum Vector {
    static let envelope =
        "RlBCS0FFQUQBAQwQAAAAHQABAgMEBQYHCAkKC83JBCkpwJEyw__KPV-GpFaKNXesucIWrPbymd1fQeNEWAdr4FXqC0xTJc7u" +
        "YA"
    static let wrapperContext =
        "RlBCS1dSQVAyAAAAAgAAABFmZWFybGVzc3dhbGxldC5pbwAAADFvd25lcjpFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVS" +
        "RVJFUkVSRVJFUkVSRVJFAAAAC3dhbGxldC0xMjM0AAAACndhbGxldC0wMDEAAAGbdtqoAAAAAAEAAAArSWlJaUlpSWlJaUlp" +
        "SWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSQAAAAAAAAAH"
    static let ciphertextAndTag = "EdqHWPulyBeuweNuZYsKQhnz7NnzCDBV1ezQxotwGtprFplOmYFjrqcz_XMXYfVL"
    static let wrapper =
        "RlBCS1dSUDIAAAACMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzNERERERERERERERERERERERERERERERERERERE" +
        "RERERFVVVVVVVVVVVVVVVRHah1j7pcgXrsHjbmWLCkIZ8-zZ8wgwVdXs0MaLcBraaxaZTpmBY66nM_1zF2H1Sw"
    static let file =
        "RlBCS0dFTjIAAAACAAAAMW93bmVyOkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkUAAAAyYmFj" +
        "a3VwOmlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWcAAAArbVptWm1abVptWm1abVptWm1abVpt" +
        "Wm1abVptWm1abVptWm1abVptWm1aawAAAAAAAAAGAaqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqAAAAAAAAAAel" +
        "tvq0FO-KdyECXGV4FewRuHI8_cYuxxZiMnC2yqy0kAAAAZt22qgAAAAAAQAAAElGUEJLQUVBRAEBDBAAAAAdAAECAwQFBgcI" +
        "CQoLzckEKSnAkTLD_8o9X4akVoo1d6y5whas9vKZ3V9B40RYB2vgVeoLTFMlzu5gAAAAAQAAACtJaUlpSWlJaUlpSWlJaUlp" +
        "SWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJAAAAiEZQQktXUlAyAAAAAjMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMz" +
        "MzMzRERERERERERERERERERERERERERERERERERERERERERVVVVVVVVVVVVVVVUR2odY-6XIF67B425liwpCGfPs2fMIMFXV" +
        "7NDGi3Aa2msWmU6ZgWOupzP9cxdh9Us"
    static let v1Wrapper =
        "RlBCS1dSUDEAAAABAAAAzEZQQktXUkFQMQAAAAEAAAARZmVhcmxlc3N3YWxsZXQuaW8AAAAxb3duZXI6RVJFUkVSRVJFUkVS" +
        "RVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRQAAAAt3YWxsZXQtMTIzNAAAAAp3YWxsZXQtMDAxAAAAEWFsaWNlQGV4" +
        "YW1wbGUuY29tAAABm3baqAAAAAABAAAAK0lpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUkAAAAA" +
        "AAAABzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzRERERERERERERERERERERERERERERERERERERERERERVVVVV" +
        "VVVVVVVVVVWb_Gd3p7MyTlWOYYmOqMBWsEMlhBOns3FyS0hPwKbIzy7OjhmmEgxg_7ZBF-UaCzk"
    static let v1File =
        "RlBCS0dFTjEAAAABAAAAMW93bmVyOkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkUAAAAyYmFj" +
        "a3VwOmlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWcAAAArbVptWm1abVptWm1abVptWm1abVpt" +
        "Wm1abVptWm1abVptWm1abVptWm1aawAAAAAAAAAGAaqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqAAAAAAAAAAel" +
        "tvq0FO-KdyECXGV4FewRuHI8_cYuxxZiMnC2yqy0kAAAAAt3YWxsZXQtMTIzNAAAAAp3YWxsZXQtMDAxAAAAEWFsaWNlQGV4" +
        "YW1wbGUuY29tAAABm3baqAAAAAABAAAASUZQQktBRUFEAQEMEAAAAB0AAQIDBAUGBwgJCgvNyQQpKcCRMsP_yj1fhqRWijV3" +
        "rLnCFqz28pndXycc9BV_7i3LULByUTNwH1QAAAABAAAAK0lpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlp" +
        "SWlJaUkAAAFYRlBCS1dSUDEAAAABAAAAzEZQQktXUkFQMQAAAAEAAAARZmVhcmxlc3N3YWxsZXQuaW8AAAAxb3duZXI6RVJF" +
        "UkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRVJFUkVSRQAAAAt3YWxsZXQtMTIzNAAAAAp3YWxsZXQtMDAxAAAA" +
        "EWFsaWNlQGV4YW1wbGUuY29tAAABm3baqAAAAAABAAAAK0lpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlpSWlJaUlp" +
        "SWlJaUkAAAAAAAAABzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzRERERERERERERERERERERERERERERERERERE" +
        "RERERERVVVVVVVVVVVVVVVWb_Gd3p7MyTlWOYYmOqMBWsEMlhBOns3FyS0hPwKbIzy7OjhmmEgxg_7ZBF-UaCzk"
}
