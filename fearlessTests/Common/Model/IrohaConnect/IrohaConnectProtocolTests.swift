import CryptoKit
import XCTest
@testable import fearless

final class IrohaConnectProtocolTests: XCTestCase {
    private typealias Vectors = IrohaConnectWebVectors

    // MARK: - Primitives and network

    func testCRC64_whenNoritoCheckInput_thenMatchesWeb() {
        XCTAssertEqual(String(IrohaConnectNorito.crc64(Data("123456789".utf8)), radix: 16), Vectors.string("primitives", "crc64CheckValueHex"))
        XCTAssertEqual(IrohaConnectNorito.crc64(Data()), 0)
    }

    func testNetworkID_whenTairaLiteral_thenDecodesTheWebBytes() throws {
        let taira = try IrohaConnectNetworkID.parse(Vectors.string("network", "tairaNetworkIdLiteral"))
        XCTAssertEqual(taira, .taira)
        XCTAssertEqual(taira.bytes, Vectors.bytes("network", "tairaNetworkIdHex"))
        let other = try IrohaConnectNetworkID.parse(Vectors.string("network", "otherNetworkIdLiteral"))
        XCTAssertEqual(other.bytes, Vectors.bytes("network", "otherNetworkIdHex"))
        XCTAssertEqual(IrohaConnectProfile.taira.networkPrefix, Vectors.section("network")["networkPrefix"] as? Int)
    }

    func testNetworkID_whenMalformed_thenRejects() {
        let literal = IrohaConnectNetworkID.taira.literal
        let malformed = [
            literal.lowercased(),
            literal.replacingOccurrences(of: "#21F5", with: "#21F4"),
            literal.replacingOccurrences(of: "hash:", with: "hush:"),
            String(literal.dropLast()),
            // An unmarked hash (last byte even) is not a NetworkId.
            "hash:" + String(repeating: "07", count: 31) + "06#" + IrohaConnectNetworkID.crc16Literal("hash:" + String(repeating: "07", count: 31) + "06")
        ]
        for value in malformed {
            XCTAssertThrowsError(try IrohaConnectNetworkID.parse(value), value)
        }
    }

    // MARK: - Links

    func testWalletURI_whenTairaInvitation_thenBindsSidAndBuildsTheRelaySocket() throws {
        let link = Vectors.section("link")
        let parsed = try IrohaConnectWalletURI.parse(Vectors.string("link", "uri"))

        XCTAssertEqual(parsed.scheme, "iroha")
        XCTAssertEqual(parsed.profile, .taira)
        XCTAssertEqual(parsed.sessionIDLiteral, link["sid"] as? String)
        XCTAssertEqual(parsed.sessionID, Vectors.bytes("link", "sidHex"))
        XCTAssertEqual(parsed.appPublicKey, Vectors.bytes("link", "appPublicKeyHex"))
        XCTAssertEqual(parsed.nonce, Vectors.bytes("link", "nonceHex"))
        XCTAssertEqual(parsed.token, link["token"] as? String)
        XCTAssertEqual(parsed.relayToken, link["relay"] as? String)
        XCTAssertEqual(parsed.webSocketURL.absoluteString, link["webSocketUrl"] as? String)
        XCTAssertEqual(parsed.webSocketSubprotocol, link["webSocketProtocol"] as? String)
        XCTAssertEqual(try IrohaConnectWalletURI.parse(Vectors.string("link", "irohaconnectUri")).scheme, "irohaconnect")
        XCTAssertEqual(
            IrohaConnectWireCodec.relayAuthHash(sessionID: parsed.sessionID, relayToken: parsed.relayToken),
            Vectors.bytes("link", "relayAuthHashHex")
        )
    }

    func testWalletURI_whenNotAnExactCurrentInvitation_thenRefusesWithTheWebCode() throws {
        let invalid = try XCTUnwrap(Vectors.section("link")["invalid"] as? [[String: Any]])
        XCTAssertEqual(invalid.count, 24)
        for entry in invalid {
            let name = entry["name"] as? String ?? ""
            // The web pins the Nexus ledger for Connect. This app still refuses that network by name.
            let expected = name == "nexus node unpinned" ? "iroha_connect_network_unavailable" : entry["code"] as? String
            XCTAssertThrowsError(try IrohaConnectWalletURI.parse(entry["uri"] as? String ?? ""), name) { error in
                XCTAssertEqual((error as? IrohaConnectError)?.code, expected, name)
            }
        }
        XCTAssertThrowsError(try IrohaConnectWalletURI.parse(String(repeating: "a", count: 5000)))
        XCTAssertThrowsError(try IrohaConnectWalletURI.parse(""))
    }

    func testErrors_whenShown_thenUseShortActionableText() {
        let errors: [IrohaConnectError] = [
            .invalidLink("x"), .retiredLink, .unknownNetwork, .networkUnavailable, .wrongNode, .invalidFrame("x")
        ]
        XCTAssertEqual(Set(errors.map(\.code)).count, errors.count)
        for error in errors {
            let text = error.localizedDescription
            XCTAssertFalse(text.isEmpty)
            XCTAssertLessThan(text.count, 100, text)
        }
    }

    // MARK: - Plain frames

    func testOpenFrame_whenCapturedFromLiveTaira_thenDecodesMetadataAndPermissions() throws {
        let capture = try XCTUnwrap(Vectors.section("frames")["tairaOpenCapture"] as? [String: Any])
        let sid = try XCTUnwrap(Data(base64Encoded: (capture["sid"] as? String ?? "")
                .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="))
        let frameBytes = try XCTUnwrap(Data(irohaConnectHex: capture["frameHex"] as? String ?? ""))

        // Taira spoke data model 4 then. SORA Nexus still does.
        let frame = try IrohaConnectWireCodec.decodeFrame(frameBytes, sessionID: sid, agreement: .x25519)
        XCTAssertThrowsError(try IrohaConnectWireCodec.decodeFrame(frameBytes, sessionID: sid, agreement: .mlKEM768))

        XCTAssertEqual(frame.direction, .appToWallet)
        XCTAssertEqual(frame.sequence, 1)
        guard case let .control(.open(open)) = frame.kind else {
            return XCTFail("expected Open")
        }
        XCTAssertEqual(open.appPublicKey.irohaConnectHex, capture["appPublicKeyHex"] as? String)
        XCTAssertEqual(open.networkID.irohaConnectHex, capture["networkIdHex"] as? String)
        XCTAssertEqual(open.appMetadata, IrohaConnectAppMetadata(name: "Fearless capture", url: "https://example.org", iconHash: nil))
        XCTAssertEqual(open.permissions, IrohaConnectPermissions(methods: ["sign_transaction", "sign_raw"], events: [], resources: nil))

        XCTAssertThrowsError(try IrohaConnectWireCodec.decodeFrame(frameBytes, sessionID: Data(repeating: 1, count: 32), agreement: .x25519)) {
            XCTAssertEqual(($0 as? IrohaConnectError)?.code, "iroha_connect_invalid_frame")
        }
        XCTAssertThrowsError(try IrohaConnectWireCodec.decodeFrame(frameBytes.prefix(900), sessionID: sid, agreement: .x25519))
        XCTAssertThrowsError(try IrohaConnectWireCodec.decodeFrame(frameBytes + Data([0]), sessionID: sid, agreement: .x25519))
        XCTAssertThrowsError(try IrohaConnectWireCodec.decodeFrame(Data(), sessionID: sid, agreement: .x25519))
    }

    func testApproval_whenBuiltForTheWebInputs_thenPreimageAndFrameMatchByteForByte() throws {
        let link = try IrohaConnectWalletURI.parse(Vectors.string("link", "uri"))
        let account = try XCTUnwrap(Vectors.section("frames")["account"] as? [String: Any])
        let accountID = try XCTUnwrap(account["accountId"] as? String)
        let share = Vectors.walletShare("frames").publicShare
        XCTAssertEqual(share, Vectors.bytes("frames", "walletShareHex"))
        let accountKey = try IrohaConnectAccountKey.ed25519(XCTUnwrap(Data(irohaConnectHex: account["publicKeyHex"] as? String ?? "")))

        let preimage = try IrohaConnectWireCodec.approvalPreimage(IrohaConnectWireCodec.ApprovalInput(
            sessionID: link.sessionID,
            networkID: link.networkID.bytes,
            appPublicKey: link.appPublicKey,
            agreement: .mlKEM768,
            walletShare: share,
            accountID: accountID,
            accountKey: accountKey,
            permissionsField: Data([0]),
            relayToken: link.relayToken
        ))
        XCTAssertEqual(preimage, Vectors.bytes("frames", "approvalPreimageWithoutPermissionsHex"))

        let signature = Vectors.bytes("frames", "approveSignatureWithoutPermissionsHex")
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: accountKey.bytes)
        XCTAssertTrue(publicKey.isValidSignature(signature, for: preimage))
        func frame(
            agreement: IrohaConnectKeyAgreement = .mlKEM768, share: Data = share, key: IrohaConnectAccountKey = accountKey,
            permissions: Data = Data([0]), signature: Data = signature
        ) throws -> Data {
            try IrohaConnectWireCodec.encodeApproveFrame(
                sessionID: link.sessionID, sequence: 1, agreement: agreement, walletShare: share, accountID: accountID,
                accountKey: key, permissionsField: permissions, signature: .ed25519(signature)
            )
        }
        XCTAssertEqual(try frame(), Vectors.bytes("frames", "approveFrameWithoutPermissionsHex"))
        XCTAssertThrowsError(try frame(permissions: Data([7])))
        XCTAssertThrowsError(try frame(signature: Data(repeating: 1, count: 63)))
        XCTAssertThrowsError(try frame(share: Data(repeating: 1, count: 32)))
        XCTAssertThrowsError(try frame(key: .ed25519(Data(repeating: 1, count: 31))))
        XCTAssertThrowsError(try frame(key: IrohaConnectAccountKey(algorithm: .secp256k1, bytes: Data(repeating: 2, count: 33))))
        XCTAssertThrowsError(try frame(agreement: .x25519))
    }

    func testControlFrames_whenEncoded_thenMatchTheWebAndStayBinary() throws {
        let sid = Vectors.bytes("link", "sidHex")
        XCTAssertEqual(
            try IrohaConnectWireCodec.encodeRejectFrame(
                sessionID: sid,
                sequence: 2,
                code: 4001,
                codeID: "user_rejected",
                reason: "The wallet user rejected the connection."
            ),
            Vectors.bytes("frames", "rejectFrameHex")
        )
        let ping = try IrohaConnectWireCodec.encodePingFrame(sessionID: sid, sequence: 3, nonce: 0xFFFF_FFFF_FFFF_FFFE)
        XCTAssertEqual(ping, Vectors.bytes("frames", "pingFrameHex"))
        XCTAssertEqual(
            try IrohaConnectWireCodec.decodeFrame(ping, sessionID: sid, agreement: .mlKEM768),
            IrohaConnectFrame(direction: .walletToApp, sequence: 3, kind: .control(.ping(0xFFFF_FFFF_FFFF_FFFE)))
        )
        XCTAssertEqual(
            try IrohaConnectWireCodec.encodePongFrame(sessionID: sid, sequence: 4, nonce: 7),
            Vectors.bytes("frames", "pongFrameHex")
        )
        XCTAssertThrowsError(try IrohaConnectWireCodec.encodeRejectFrame(sessionID: sid, sequence: 2, code: 1, codeID: "9bad", reason: "x"))
        XCTAssertThrowsError(try IrohaConnectWireCodec.encodePingFrame(sessionID: sid, sequence: 0, nonce: 1))
    }

    // MARK: - Keys and envelopes

    func testDirectionKeys_whenDerived_thenMatchTheWebKeys() throws {
        let keys = try directionKeys()
        XCTAssertEqual(keys.appKey.withUnsafeBytes { Data($0) }, Vectors.bytes("frames", "appKeyHex"))
        XCTAssertEqual(keys.walletKey.withUnsafeBytes { Data($0) }, Vectors.bytes("frames", "walletKeyHex"))
    }

    func testEnvelopes_whenSealed_thenMatchTheWebFramesAndOnlyTheAppKeyOpensAppCiphertext() throws {
        let sid = Vectors.bytes("link", "sidHex")
        let keys = try directionKeys()
        XCTAssertEqual(
            try IrohaConnectWireCodec.sealEnvelope(keys: keys, sessionID: sid, sequence: 5, payload: .signResultOK(.ed25519(Data(repeating: 7, count: 64)))),
            Vectors.bytes("frames", "sealedSignResultOkHex")
        )
        XCTAssertEqual(
            try IrohaConnectWireCodec.sealEnvelope(
                keys: keys,
                sessionID: sid,
                sequence: 6,
                payload: .signResultError(code: "SIGNING_KEY_REQUIRED", message: "no key")
            ),
            Vectors.bytes("frames", "sealedSignResultErrHex")
        )
        let close = try IrohaConnectWireCodec.sealEnvelope(
            keys: keys,
            sessionID: sid,
            sequence: 7,
            payload: .close(code: 1000, reason: "The wallet disconnected.", retryable: false)
        )
        XCTAssertEqual(close, Vectors.bytes("frames", "sealedCloseHex"))

        let decoded = try IrohaConnectWireCodec.decodeFrame(close, sessionID: sid, agreement: .mlKEM768)
        guard case let .ciphertext(aead) = decoded.kind else {
            return XCTFail("expected ciphertext")
        }
        // The wallet opens only app ciphertext, and wallet ciphertext never authenticates under the app key.
        XCTAssertThrowsError(try IrohaConnectWireCodec.openEnvelope(
            keys: keys, sessionID: sid, sequence: 7, direction: .walletToApp, aead: aead
        ))
        XCTAssertThrowsError(try IrohaConnectWireCodec.openEnvelope(
            keys: keys, sessionID: sid, sequence: 7, direction: .appToWallet, aead: aead
        ))
    }

    // MARK: - Recorded session

    /// Replays the session the upstream app SDK held with the web wallet: every wallet frame the iOS engine
    /// produces must equal the web wallet's, given the same session key and the web's signatures.
    func testEngine_whenReplayingTheWebSession_thenEveryWalletFrameMatches() throws {
        let transcript = Vectors.transcript
        XCTAssertEqual(transcript.count, 11)
        let appFrames = transcript.filter { $0.direction == "app-to-wallet" }.map(\.frame)
        let walletFrames = transcript.filter { $0.direction == "wallet-to-app" }.map(\.frame)
        XCTAssertEqual(appFrames.count, 6)
        XCTAssertEqual(walletFrames.count, 5)
        let link = Vectors.sessionLink
        let account = Vectors.sessionAccount
        guard case let .control(.ping(webNonce)) = try IrohaConnectWireCodec.decodeFrame(walletFrames[4], sessionID: link.sessionID, agreement: .mlKEM768).kind else {
            return XCTFail("expected the web keepalive ping")
        }
        let engine = IrohaConnectProtocolEngine(link: link, pingNonce: webNonce &- 1, makeRequestID: { "request" })

        // Open
        let opened = try engine.receive(appFrames[0]) { account }
        XCTAssertTrue(opened.frames.isEmpty)
        guard case let .openRequested(open)? = opened.events.first else {
            return XCTFail("expected the Open request")
        }
        XCTAssertEqual(open.appMetadata, IrohaConnectAppMetadata(name: "Fearless vectors", url: "https://fearlesswallet.io", iconHash: nil))
        XCTAssertEqual(open.permissions?.methods, ["sign_transaction", "sign_raw"])
        XCTAssertEqual(engine.phase, .sessionApproval)

        // Approve
        let walletShare = Vectors.walletShare()
        let preimage = try engine.approvalPreimage(walletShare: walletShare)
        let approveSignature = Vectors.approveSignature(walletFrames[0])
        XCTAssertTrue(try Curve25519.Signing.PublicKey(rawRepresentation: account.publicKey).isValidSignature(approveSignature, for: preimage))
        XCTAssertEqual(try engine.approveSession(walletShare: walletShare, signature: approveSignature), walletFrames[0])
        XCTAssertEqual(engine.phase, .connected)

        // Transfer: reviewed, then signed with the web's signature over the same payload hash.
        let transfer = try engine.receive(appFrames[1]) { account }
        guard case let .signatureRequested(request)? = transfer.events.first else {
            return XCTFail("expected a transfer review")
        }
        XCTAssertEqual(request.payloadHash.irohaConnectHex, Vectors.string("session", "transferPayloadHashHex"))
        XCTAssertEqual(request.review.kind, .transfer)
        XCTAssertEqual(request.review.transfer?.quantity, "0.001")
        let webReview = try XCTUnwrap(Vectors.section("session")["transferReview"] as? [String: Any])
        IrohaConnectTransactionReviewTests.assertReview(request.review, equals: webReview)
        let transferSignature = Vectors.bytes("session", "transferSignatureHex")
        XCTAssertTrue(try Curve25519.Signing.PublicKey(rawRepresentation: account.publicKey).isValidSignature(transferSignature, for: request.payloadHash))
        XCTAssertEqual(try engine.approveRequest(request.requestID, signature: transferSignature), walletFrames[1])

        // Contract call: reviewed, then declined.
        let call = try engine.receive(appFrames[2]) { account }
        guard case let .signatureRequested(callRequest)? = call.events.first else {
            return XCTFail("expected a contract-call review")
        }
        XCTAssertEqual(callRequest.review.calls?.first?.entrypoint, "place_order")
        XCTAssertEqual(try engine.rejectRequest(callRequest.requestID), walletFrames[2])

        // Raw: refused with SIGNING_KEY_REQUIRED, nothing signed.
        let raw = try engine.receive(appFrames[3]) { account }
        XCTAssertEqual(raw.frames, [walletFrames[3]])
        XCTAssertEqual(raw.events, [.refused(code: "SIGNING_KEY_REQUIRED", notice: .rawSigningUnavailable)])

        // Keepalive ping and the app's pong.
        XCTAssertEqual(try engine.keepAlivePing(), walletFrames[4])
        XCTAssertEqual(try engine.receive(appFrames[4]) { account }, IrohaConnectProtocolEngine.Reaction())

        // The app closes the session.
        XCTAssertEqual(try engine.receive(appFrames[5]) { account }.events, [.closedByApp])
        XCTAssertEqual(engine.phase, .closed)
        XCTAssertNil(try engine.keepAlivePing())
    }

    func testEngine_whenFramesAreReplayedReorderedOrEarly_thenFailsClosed() throws {
        let appFrames = Vectors.transcript.filter { $0.direction == "app-to-wallet" }.map(\.frame)
        let account = Vectors.sessionAccount

        // Data before Open.
        XCTAssertThrowsError(try IrohaConnectProtocolEngine(link: Vectors.sessionLink).receive(appFrames[1]) { account })

        // A replayed Open.
        let replay = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        _ = try replay.receive(appFrames[0]) { account }
        XCTAssertThrowsError(try replay.receive(appFrames[0]) { account })

        // Ciphertext before the wallet approved: the frame is in sequence but there are no keys yet.
        let early = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        _ = try early.receive(appFrames[0]) { account }
        XCTAssertThrowsError(try early.receive(appFrames[1]) { account })

        // A wallet-direction frame relayed back to the wallet.
        let mirrored = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        let ping = try IrohaConnectWireCodec.encodePingFrame(sessionID: Vectors.sessionLink.sessionID, sequence: 1, nonce: 1)
        XCTAssertThrowsError(try mirrored.receive(ping) { account })

        // No usable account: the Open is not answered.
        let noAccount = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        XCTAssertThrowsError(try noAccount.receive(appFrames[0]) { throw IrohaConnectAccountProviderError.accountUnavailable })

        // Wallet decisions outside their phase.
        let idle = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        XCTAssertThrowsError(try idle.approvalPreimage(walletShare: idle.makeWalletShare()))
        XCTAssertThrowsError(try idle.rejectSession())
        XCTAssertThrowsError(try idle.approveRequest("x", signature: Data(count: 64)))
        XCTAssertNil(try idle.keepAlivePing())
        XCTAssertNil(idle.disconnect())
    }

    func testEngine_whenTheWalletEndsTheSession_thenTellsTheAppFirst() throws {
        let appFrames = Vectors.transcript.filter { $0.direction == "app-to-wallet" }.map(\.frame)
        let account = Vectors.sessionAccount

        let pendingApproval = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        _ = try pendingApproval.receive(appFrames[0]) { account }
        let cancel = try XCTUnwrap(pendingApproval.disconnect())
        guard case let .control(.reject(code, codeID, _)) = try IrohaConnectWireCodec.decodeFrame(cancel, sessionID: Vectors.sessionLink.sessionID, agreement: .mlKEM768).kind else {
            return XCTFail("expected a Reject frame")
        }
        XCTAssertEqual(code, 4001)
        XCTAssertEqual(codeID, "user_rejected")

        let connected = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        _ = try connected.receive(appFrames[0]) { account }
        // A key exchange of the other data model never opens this session.
        let retired = try IrohaConnectWalletShare(agreement: .x25519, appPublicKey: Data([9] + [UInt8](repeating: 0, count: 31)))
        XCTAssertThrowsError(try connected.approveSession(walletShare: retired, signature: Data(repeating: 1, count: 64)))
        _ = try connected.approveSession(walletShare: connected.makeWalletShare(), signature: Data(repeating: 1, count: 64))
        let close = try XCTUnwrap(connected.disconnect())
        guard case .ciphertext = try IrohaConnectWireCodec.decodeFrame(close, sessionID: Vectors.sessionLink.sessionID, agreement: .mlKEM768).kind else {
            return XCTFail("expected a sealed Close")
        }
        XCTAssertEqual(connected.phase, .closed)
        XCTAssertNil(connected.disconnect())
    }

    func testEngine_whenTheAppAsksTwiceOrWithoutPermission_thenRefusesWithoutAsking() throws {
        let appFrames = Vectors.transcript.filter { $0.direction == "app-to-wallet" }.map(\.frame)
        let account = Vectors.sessionAccount
        let engine = IrohaConnectProtocolEngine(link: Vectors.sessionLink)
        _ = try engine.receive(appFrames[0]) { account }
        _ = try engine.approveSession(walletShare: Vectors.walletShare(), signature: Vectors.approveSignature(Vectors.transcript[1].frame))
        _ = try engine.receive(appFrames[1]) { account }
        XCTAssertNotNil(engine.pending)

        // The app's next request arrives while the transfer is still under review.
        let second = try engine.receive(appFrames[2]) { account }
        XCTAssertEqual(second.events, [.refused(code: "REQUEST_IN_FLIGHT", notice: .requestInProgress)])
        XCTAssertEqual(second.frames.count, 1)
        XCTAssertEqual(engine.phase, .requestApproval)

        let pendingID = try XCTUnwrap(engine.pending?.requestID)
        XCTAssertThrowsError(try engine.approveRequest("other", signature: Data(count: 64)))
        let expired = try engine.expireRequest(pendingID)
        XCTAssertFalse(expired.isEmpty)
        XCTAssertNil(engine.pending)
        XCTAssertEqual(engine.phase, .connected)
    }

    private func directionKeys() throws -> IrohaConnectDirectionKeys {
        try IrohaConnectDirectionKeys(
            share: Vectors.walletShare("frames"),
            sessionID: Vectors.bytes("link", "sidHex")
        )
    }
}

/// hyperledger-iroha `fixtures/connect`, copied byte for byte. The account there holds an ML-DSA key, so the codec must
/// carry keys and signatures of every suite even though this wallet signs with Ed25519.
final class IrohaConnectPublishedVectorTests: XCTestCase {
    private let agreement = IrohaConnectKeyAgreement.mlKEM768

    func testSession_whenGivenTheVectorKeys_thenBindsTheIdentifierAndDerivesTheKeys() throws {
        let vector = try IrohaFixture.load("session_vectors")
        let sessionID = try bytes(vector["sid_hex"]), appKey = try bytes(vector["app_pk_hex"])
        let approval = try XCTUnwrap(vector["approval"] as? [String: Any])
        XCTAssertEqual(vector["kem"] as? String, IrohaConnectKeyAgreement.kemName)
        XCTAssertEqual(try IrohaConnectNetworkID.parse(XCTUnwrap(vector["network_id"] as? String)).bytes, try bytes(vector["network_id_hex"]))
        XCTAssertEqual(IrohaConnectWalletURI.deriveSessionID(
            agreement: agreement, networkID: try bytes(vector["network_id_hex"]), appPublicKey: appKey, nonce: try bytes(vector["nonce_hex"])
        ), sessionID)

        XCTAssertTrue(agreement.accepts(appPublicKey: appKey))
        XCTAssertFalse(IrohaConnectKeyAgreement.x25519.accepts(appPublicKey: appKey))
        let share = try IrohaConnectWalletShare(
            agreement: agreement, appPublicKey: appKey, entropy: try bytes(vector["wallet_encapsulation_coins_hex"])
        )
        XCTAssertEqual(share.publicShare, try bytes(approval["wallet_ct_hex"]))
        let keys = try IrohaConnectDirectionKeys(share: share, sessionID: sessionID)
        XCTAssertEqual(keys.appKey.withUnsafeBytes { Data($0) }, try bytes(vector["k_app_hex"]))
        XCTAssertEqual(keys.walletKey.withUnsafeBytes { Data($0) }, try bytes(vector["k_wallet_hex"]))
    }

    func testApproval_whenBuiltForTheVectorAccount_thenMatchesByteForByte() throws {
        let vector = try IrohaFixture.load("session_vectors")
        let approval = try XCTUnwrap(vector["approval"] as? [String: Any])
        let tokens = try XCTUnwrap(vector["tokens"] as? [String: Any])
        let approve = try XCTUnwrap(IrohaFixture.load("relay_frames_v1")["approve"] as? [String: Any])
        let sessionID = try bytes(vector["sid_hex"]), relayToken = try XCTUnwrap(tokens["relay"] as? String)
        let accountID = try XCTUnwrap(approval["account_id"] as? String)
        let accountKey = try IrohaConnectAccountKey(algorithm: .mlDSA65, bytes: bytes(approval["account_public_key_hex"]))
        let share = try bytes(approval["wallet_ct_hex"])

        XCTAssertEqual(IrohaConnectWireCodec.relayAuthHash(sessionID: sessionID, relayToken: relayToken), try bytes(vector["relay_auth_hash_hex"]))
        XCTAssertEqual(try IrohaConnectWireCodec.publicKeyFrame(accountKey), try bytes(approval["account_public_key_frame_hex"]))
        XCTAssertEqual(try IrohaConnectWireCodec.approvalPreimage(IrohaConnectWireCodec.ApprovalInput(
            sessionID: sessionID, networkID: bytes(vector["network_id_hex"]), appPublicKey: bytes(vector["app_pk_hex"]),
            agreement: agreement, walletShare: share, accountID: accountID, accountKey: accountKey,
            permissionsField: Data([0]), relayToken: relayToken
        )), try bytes(approval["approve_preimage_hex"]))
        XCTAssertEqual(try IrohaConnectWireCodec.encodeApproveFrame(
            sessionID: sessionID, sequence: 1, agreement: agreement, walletShare: share, accountID: accountID, accountKey: accountKey,
            permissionsField: Data([0]), signature: IrohaConnectSignature(algorithm: .mlDSA65, bytes: bytes(approval["signature_hex"]))
        ), try bytes(approve["hex"]))
    }

    func testFrames_whenTheAppSendsThem_thenDecode() throws {
        let frames = try IrohaFixture.load("relay_frames_v1")
        let open = try XCTUnwrap(frames["open"] as? [String: Any]), close = try XCTUnwrap(frames["close"] as? [String: Any])
        let sessionID = try bytes(open["sid_hex"])
        guard case let .control(.open(request)) = try IrohaConnectWireCodec.decodeFrame(
            bytes(open["hex"]), sessionID: sessionID, agreement: agreement
        ).kind else { return XCTFail("expected Open") }
        XCTAssertEqual(request.appPublicKey, try bytes(open["app_pk_hex"]))
        XCTAssertThrowsError(try IrohaConnectWireCodec.decodeFrame(bytes(open["hex"]), sessionID: sessionID, agreement: .x25519))
        guard case .control(.close) = try IrohaConnectWireCodec.decodeFrame(
            bytes(close["hex"]), sessionID: sessionID, agreement: agreement
        ).kind else { return XCTFail("expected Close") }
    }

    func testSignResult_whenSealed_thenMatchesByteForByte() throws {
        let vector = try IrohaFixture.load("session_vectors"), result = try IrohaFixture.load("sign_result_ok_v1")
        let share = try IrohaConnectWalletShare(
            agreement: agreement, appPublicKey: bytes(vector["app_pk_hex"]), entropy: bytes(vector["wallet_encapsulation_coins_hex"])
        )
        let sessionID = try bytes(vector["sid_hex"])
        XCTAssertEqual(try IrohaConnectWireCodec.sealEnvelope(
            keys: IrohaConnectDirectionKeys(share: share, sessionID: sessionID), sessionID: sessionID, sequence: 2,
            payload: .signResultOK(IrohaConnectSignature(algorithm: .mlDSA65, bytes: bytes(result["signature_hex"])))
        ), try XCTUnwrap(Data(base64Encoded: XCTUnwrap(result["frame_base64"] as? String))))
    }

    private func bytes(_ value: Any?) throws -> Data {
        try XCTUnwrap(Data(irohaConnectHex: XCTUnwrap(value as? String)))
    }
}

/// SORA Nexus still speaks data model 4, whose frames must not change by a byte. The values were recorded from the web
/// wallet and the official SDK on 2026-11-21, when Taira still used that data model.
final class IrohaConnectEarlierProtocolTests: XCTestCase {
    func testFrames_whenTheNetworkUsesDataModelFour_thenMatchTheEarlierRecording() throws {
        let sessionID = try hex("b93663ab1c5a9febef893a34dfbcc8aed99d9cba58e27a06d688293d221695ba")
        let networkID = try hex("4978d0bd15fc32b834672b27bbd8a03653b1df060a1eee7e9374d29af3886d91")
        let accountID = "testuﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y"
        let accountKey = try IrohaConnectAccountKey.ed25519(hex("8dea60946dd00558e61254c7aadeccabd1e39d5b9a12a45b678e22209f19426f"))
        let appKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 1, count: 32)).publicKey.rawRepresentation
        XCTAssertEqual(IrohaConnectWalletURI.deriveSessionID(
            agreement: .x25519, networkID: networkID, appPublicKey: appKey, nonce: Data(1 ... 16)
        ), sessionID)

        let share = try IrohaConnectWalletShare(agreement: .x25519, appPublicKey: appKey, entropy: Data(repeating: 2, count: 32))
        XCTAssertEqual(share.publicShare, try hex("ce8d3ad1ccb633ec7b70c17814a5c76ecd029685050d344745ba05870e587d59"))
        let keys = try IrohaConnectDirectionKeys(share: share, sessionID: sessionID)
        XCTAssertEqual(keys.appKey.withUnsafeBytes { Data($0) }, try hex("f0f509fddfd6a49afc0b05314ff1fbaf92f90f00205912025bf20febffd39f5f"))
        XCTAssertEqual(keys.walletKey.withUnsafeBytes { Data($0) }, try hex("ca8ba1846147fd2bbaa1aa196a83a24c5cd7f83fabe900e2bf0b683b67e5118a"))

        let preimage = try IrohaConnectWireCodec.approvalPreimage(IrohaConnectWireCodec.ApprovalInput(
            sessionID: sessionID, networkID: networkID, appPublicKey: appKey, agreement: .x25519,
            walletShare: share.publicShare, accountID: accountID, accountKey: accountKey,
            permissionsField: Data([0]), relayToken: "ZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmZmY"
        ))
        XCTAssertEqual(digest(preimage), "e32d353bfd75ad680543ec7df46f23478f12a26e3cb904b34cd7afc1503482d7")
        XCTAssertNil(preimage.range(of: Data("account_public_key".utf8)), "the address of data model 4 holds the key")

        let signature = try IrohaConnectSignature.ed25519(hex(
            "0d6e3be66d2c5f172c9688d0743d359139bd9863684e9721a2c6e3486816ca209eaacc3157f611f3aa0aa43e8749d97c3e9ea92dc6dfdf04ad800b2f89343305"
        ))
        let approve = try IrohaConnectWireCodec.encodeApproveFrame(
            sessionID: sessionID, sequence: 1, agreement: .x25519, walletShare: share.publicShare, accountID: accountID,
            accountKey: accountKey, permissionsField: Data([0]), signature: signature
        )
        XCTAssertEqual(digest(approve), "217991b9d109b7a5a56cc5e2e05a4073fde37a137667a2a71348c0779a85a302")
        let result = try IrohaConnectWireCodec.sealEnvelope(
            keys: keys, sessionID: sessionID, sequence: 5, payload: .signResultOK(.ed25519(Data(repeating: 7, count: 64)))
        )
        XCTAssertEqual(digest(result), "ce580696fc3870dc3038f756322f5af0719dbba882881448758fa1309caf1f49")
        // That protocol has no other signature suite.
        XCTAssertThrowsError(try IrohaConnectWireCodec.encodeWalletPayload(
            .signResultOK(IrohaConnectSignature(algorithm: .mlDSA65, bytes: Data(repeating: 7, count: 3309))), agreement: .x25519
        ))
    }

    private func hex(_ value: String) throws -> Data { try XCTUnwrap(Data(irohaConnectHex: value)) }
    private func digest(_ value: Data) -> String { Data(SHA256.hash(data: value)).irohaConnectHex }
}
