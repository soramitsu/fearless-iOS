import Foundation

enum RelayMessage {
    case open(IrohaConnectOpenFrame)
    case ping(UInt64)
    case closed
    case serverEvent
    case ciphertext(Data)
}

/// Torii's bare ConnectFrameV1 encodes fixed arrays as individually length-prefixed bytes.
/// The NetworkId in Constraints and the encrypted byte buffer use packed bytes instead.
extension IrohaConnectWireCodec {
    static func relayMessage(_ bytes: Data, sessionID: Data) throws -> (sequence: UInt64, message: RelayMessage) {
        guard bytes.count <= maximumFrameSize else { throw IrohaConnectError.messageTooLarge }
        var frame = IrohaConnectCursor(bytes)
        guard try frame.readArray32() == sessionID else { throw IrohaConnectError.sessionIDMismatch }
        guard try decodeDirection(frame.readField(maximumLength: 4)) == .appToWallet else {
            throw IrohaConnectError.invalidDirection
        }
        let sequence = try decodeUInt64(frame.readField(maximumLength: 8))
        var kind = try IrohaConnectCursor(frame.readField(maximumLength: maximumFrameSize))
        try frame.expectEnd()
        let tag = try kind.readUInt32()
        var content = try IrohaConnectCursor(kind.readField(maximumLength: maximumFrameSize))
        try kind.expectEnd()
        switch tag {
        case 0:
            let control = try content.readUInt32()
            var body = try IrohaConnectCursor(content.readField(maximumLength: maximumFrameSize))
            try content.expectEnd()
            switch control {
            case 0:
                let key = try body.readArray32()
                let meta = try decodeAppMetadata(body.readField(maximumLength: 2048))
                var constraints = try IrohaConnectCursor(body.readField(maximumLength: 40))
                let network = try constraints.readField(maximumLength: 32)
                try constraints.expectEnd()
                let permissions = try decodePermissionsOption(body.readField(maximumLength: 65536))
                try body.expectEnd()
                return (sequence, .open(.init(appPublicKey: key, appMetadata: meta, networkID: network, permissions: permissions)))
            case 3:
                return (sequence, .closed)
            case 4:
                let nonce = try decodeUInt64(body.readField(maximumLength: 8))
                try body.expectEnd()
                return (sequence, .ping(nonce))
            case 6:
                // Server-side ledger events have an independent sequence. No events are subscribed.
                return (sequence, .serverEvent)
            default:
                throw IrohaConnectError.unsupportedControl
            }
        case 1:
            guard try decodeDirection(content.readField(maximumLength: 4)) == .appToWallet else {
                throw IrohaConnectError.invalidDirection
            }
            let ciphertext = try decodeNestedBytes(content.readField(maximumLength: maximumFrameSize), maximumLength: maximumFrameSize)
            try content.expectEnd()
            return (sequence, .ciphertext(ciphertext))
        default:
            throw IrohaConnectError.unsupportedFrameKind
        }
    }

    static let accountOnly = IrohaConnectPermissions(methods: [], events: [], resources: nil)

    static let reviewedTransactions = IrohaConnectPermissions(methods: ["sign_transaction"], events: [], resources: nil)

    static func relayApproval(sessionID: Data, sequence: UInt64, walletKey: Data, account: String, signature: Data,
                              permissions: IrohaConnectPermissions = accountOnly) -> Data {
        let signatureBytes = encodeUInt64(UInt64(signature.count)) + relayArray(signature)
        let signatureFields = encodeStruct([encodeUInt32(0), signatureBytes])
        let body = encodeStruct([relayArray(walletKey), encodeString(account),
                                 encodeOption(encodePermissionsValue(permissions)), encodeOption(nil), signatureFields])
        return relayControl(sessionID, sequence, tag: 1, body: body)
    }

    static func relayPong(sessionID: Data, sequence: UInt64, nonce: UInt64) -> Data {
        relayControl(sessionID, sequence, tag: 5, body: encodeStruct([encodeUInt64(nonce)]))
    }

    static func relayRejection(sessionID: Data, sequence: UInt64) -> Data {
        let code = Data([0xA1, 0x0F]) // 4001, user rejected
        let body = encodeStruct([code, encodeString("USER_DENIED"), encodeString("Connection declined.")])
        return relayControl(sessionID, sequence, tag: 2, body: body)
    }

    static func relayCiphertext(sessionID: Data, sequence: UInt64, ciphertext: Data) -> Data {
        let body = encodeStruct([encodeUInt32(IrohaConnectDirection.walletToApp.rawValue), encodeField(ciphertext)])
        return relayFrame(sessionID, sequence, kind: 1, body: body)
    }

    enum AppRequest { case close, raw, transaction(Data) }

    static func appRequest(_ plaintext: Data, sequence: UInt64) throws -> AppRequest {
        var envelope = try IrohaConnectCursor(decodeNoritoFrame(plaintext))
        guard try decodeUInt64(envelope.readField(maximumLength: 8)) == sequence else {
            throw IrohaConnectError.invalidSequence
        }
        var payload = try IrohaConnectCursor(envelope.readField(maximumLength: maximumFrameSize))
        try envelope.expectEnd()
        switch try payload.readUInt32() {
        case 0:
            var control = try IrohaConnectCursor(payload.readField(maximumLength: maximumFrameSize))
            try payload.expectEnd()
            guard try control.readUInt32() == 0 else { throw IrohaConnectError.unsupportedControl }
            return .close
        case 1: return .raw
        case 2:
            let field = try payload.readField(maximumLength: maximumFrameSize)
            try payload.expectEnd()
            return try .transaction(decodeNestedBytes(field, maximumLength: 65_536))
        default:
            throw IrohaConnectError.unsupportedRequest
        }
    }

    static func signDenied(sequence: UInt64) -> Data {
        signingError(sequence, code: "UNAUTHORIZED", message: "This connection only shares an account.")
    }

    static func signingError(_ sequence: UInt64, code: String, message: String) -> Data {
        let fields = encodeStruct([encodeString(code), encodeString(message)])
        return encodeNoritoFrame(encodeStruct([encodeUInt64(sequence), encodeUInt32(4) + fields]))
    }

    static func closeEnvelope(sequence: UInt64) -> Data {
        // ControlAfterKey::Close { who: Wallet, code: 1000, reason, retryable: false }
        let fields = encodeStruct([encodeUInt32(1), Data([0xE8, 0x03]), encodeString("Wallet disconnected."), Data([0])])
        let payload = encodeUInt32(0) + encodeField(encodeUInt32(0) + fields)
        return encodeNoritoFrame(encodeStruct([encodeUInt64(sequence), payload]))
    }

    private static func relayControl(_ sid: Data, _ sequence: UInt64, tag: UInt32, body: Data) -> Data {
        relayFrame(sid, sequence, kind: 0, body: encodeUInt32(tag) + encodeField(body))
    }

    private static func relayFrame(_ sid: Data, _ sequence: UInt64, kind: UInt32, body: Data) -> Data {
        encodeStruct([relayArray(sid), encodeUInt32(IrohaConnectDirection.walletToApp.rawValue),
                      encodeUInt64(sequence), encodeUInt32(kind) + encodeField(body)])
    }

    private static func relayArray(_ data: Data) -> Data {
        let unit = encodeUInt64(1)
        return data.reduce(into: Data()) { result, byte in
            result.append(unit)
            result.append(byte)
        }
    }
}

private extension IrohaConnectCursor {
    mutating func readArray32() throws -> Data {
        var elements = try IrohaConnectCursor(readField(maximumLength: 32 * 9))
        var bytes = Data()
        for _ in 0..<32 {
            guard try elements.readUInt64() == 1 else { throw IrohaConnectError.invalidLength }
            bytes.append(try elements.read(1))
        }
        try elements.expectEnd()
        return bytes
    }
}
