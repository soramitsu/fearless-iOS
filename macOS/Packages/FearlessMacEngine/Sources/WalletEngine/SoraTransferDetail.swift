import Foundation
import IrohaCrypto
import WalletCore

struct SoraTransferLeg: Sendable {
    let ordinal: Int
    let from, to: String
    let amount: TokenAmount
    let fee: TokenAmount?
}

private struct SoraMovement: Hashable {
    let from, to: String
    let amount: TokenAmount

    init?(from: Any?, to: Any?, amount: Any?) {
        guard let from = soraAddress(from), let to = soraAddress(to),
              let amount = soraAmount(amount) else { return nil }
        self.from = from
        self.to = to
        self.amount = amount
    }
}

private let invalidDetail = WalletError.network("The SORA indexer returned incomplete transfer details.")

// Current events contain grouped base units. The archived indexer encoded call
// amounts as decimal XOR strings with 18 fractional digits. Neither uses Double.
private func soraAmount(_ value: Any?) -> TokenAmount? {
    if let number = value as? NSNumber {
        guard CFGetTypeID(number) != CFBooleanGetTypeID(),
              number is NSDecimalNumber || !["d", "f"].contains(String(cString: number.objCType)) else { return nil }
        return TokenAmount(units: number.stringValue, decimals: 18)
    }
    guard let text = value as? String, !text.isEmpty else { return nil }
    if text.contains(".") {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, parts[1].count <= 18,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        return TokenAmount(units: parts.joined() + String(repeating: "0", count: 18 - parts[1].count), decimals: 18)
    }
    let groups = text.split(separator: ",", omittingEmptySubsequences: false)
    guard groups.count == 1 || ((1...3).contains(groups[0].count) && groups.dropFirst().allSatisfy { $0.count == 3 })
    else { return nil }
    return TokenAmount(units: groups.joined(), decimals: 18)
}

private func assetID(_ raw: Any?) -> String? {
    let code = (raw as? [String: Any])?["code"] ?? raw
    if let id = code as? String { return id.lowercased() }
    guard let bytes = code as? [UInt8], bytes.count == 32 else { return nil }
    return "0x" + bytes.map { String(format: "%02x", $0) }.joined()
}

private func soraAddress(_ raw: Any?) -> String? {
    if let address = raw as? String, !address.isEmpty { return address }
    // Older decoded runtime events wrap AccountId32 as a one-element tuple.
    guard let tuple = raw as? [[UInt8]], tuple.count == 1, let bytes = tuple.first, bytes.count == 32 else { return nil }
    return try? SS58AddressFactory().address(fromAccountId: Data(bytes), type: 69)
}

private struct SoraExtrinsicDetail: Decodable {
    let hash, section, method: String
    let block: Int64
    let success: Int
    let signer, args_json, events_json: String?
}

private struct SoraSearchDetail: Decodable {
    let type: String
    let data: SoraExtrinsicDetail
}

private struct SoraEvent {
    let section, method: String
    let fields: [String: Any]
    let tuple: [Any]

    init(_ event: [String: Any]) throws {
        guard let section = event["s"] as? String, let method = event["m"] as? String else { throw invalidDetail }
        self.section = section.lowercased()
        self.method = method.lowercased()
        var payload = event["d"]
        if let archived = payload as? String, archived.hasPrefix("{") || archived.hasPrefix("["),
           ["transfer", "transferred", "transactionfeepaid", "feewithdrawn"].contains(self.method) {
            payload = try JSONSerialization.jsonObject(with: Data(archived.utf8))
        }
        fields = payload as? [String: Any] ?? [:]
        tuple = payload as? [Any] ?? []
    }

    func transfer(xor: String) throws -> SoraMovement? {
        guard method == "transfer" || method == "transferred" else { return nil }
        // Archived events sometimes contain only pallet/method labels and no data.
        guard !fields.isEmpty || !tuple.isEmpty else { return nil }
        let movement: SoraMovement?
        switch section {
        case "balances":
            movement = tuple.count == 3
                ? SoraMovement(from: tuple[0], to: tuple[1], amount: tuple[2])
                : SoraMovement(from: fields["from"], to: fields["to"], amount: fields["amount"] ?? fields["value"])
        case "assets", "tokens", "currencies":
            let isAssetTuple = section == "assets"
            let fieldID = fields["assetId"] ?? fields["currencyId"] ?? fields["currency_id"] ?? fields["asset_id"]
            let id: Any? = tuple.count == 4 ? tuple[isAssetTuple ? 2 : 0] : fieldID
            guard let id = assetID(id) else { throw invalidDetail }
            guard id == xor else { return nil }
            movement = tuple.count == 4
                ? SoraMovement(from: tuple[isAssetTuple ? 0 : 1], to: tuple[isAssetTuple ? 1 : 2], amount: tuple[3])
                : SoraMovement(from: fields["from"], to: fields["to"], amount: fields["amount"])
        default: return nil
        }
        guard let movement else { throw invalidDetail }
        return movement
    }

    func chargedFee(for address: String) -> TokenAmount? {
        if section == "transactionpayment", method == "transactionfeepaid" {
            if soraAddress(fields["who"]) == address { return soraAmount(fields["actualFee"]) }
            if tuple.count == 3, soraAddress(tuple[0]) == address { return soraAmount(tuple[1]) }
        }
        if section == "xorfee", method == "feewithdrawn", tuple.count == 2, soraAddress(tuple[0]) == address {
            return soraAmount(tuple[1])
        }
        return nil
    }
}

extension NetworkServices {
    static func soraTransferDetails(_ data: Data, hash: String, block: Int64, address: String,
                                    legacySearch: Bool) throws -> [SoraTransferLeg] {
        let detail: SoraExtrinsicDetail
        if legacySearch {
            let result = try JSONDecoder().decode(SoraSearchDetail.self, from: data)
            guard result.type == "extrinsic" else { throw invalidDetail }
            detail = result.data
        } else {
            detail = try JSONDecoder().decode(SoraExtrinsicDetail.self, from: data)
        }
        guard detail.hash.lowercased() == hash.lowercased(), detail.block == block else { throw invalidDetail }

        var movements: [(index: Int, movement: SoraMovement)] = []
        var fee: TokenAmount?
        if let json = detail.events_json {
            guard let events = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] else { throw invalidDetail }
            // Native transfers may emit both Balances.Transfer and Assets.Transfer.
            // Count each identical occurrence within its pallet, so repeated real
            // transfers to the same recipient survive mirrored events in a batch.
            var palletCounts: [String: [SoraMovement: Int]] = [:]
            var seenCounts: [SoraMovement: Int] = [:]
            for (index, record) in events.enumerated() {
                let event = try SoraEvent(record)
                if let actualFee = event.chargedFee(for: address) { fee = actualFee }
                guard let movement = try event.transfer(xor: soraXorAssetID),
                      movement.from == address || movement.to == address else { continue }
                palletCounts[event.section, default: [:]][movement, default: 0] += 1
                let occurrence = palletCounts[event.section]?[movement] ?? 0
                if occurrence > seenCounts[movement, default: 0] {
                    movements.append((index, movement))
                    seenCounts[movement] = occurrence
                }
            }
        }
        if movements.isEmpty, detail.success == 1, let movement = try historicalCall(detail),
           movement.from == address || movement.to == address {
            movements.append((0, movement))
        }
        // A batch pays one fee. Attribute it once, to the first outgoing leg of
        // the fee payer. A recipient does not pay the sender's transaction fee.
        let feeIndex = movements.first { $0.movement.from == address }?.index
        return movements.reversed().map { index, movement in
            SoraTransferLeg(ordinal: index, from: movement.from, to: movement.to, amount: movement.amount,
                            fee: index == feeIndex ? fee : nil)
        }
    }

    private static func historicalCall(_ detail: SoraExtrinsicDetail) throws -> SoraMovement? {
        let pallet = detail.section.lowercased()
        guard ["assets", "balances"].contains(pallet),
              ["transfer", "transferallowdeath", "transferkeepalive"].contains(detail.method.lowercased()),
              let json = detail.args_json else { return nil }
        guard let args = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { throw invalidDetail }
        if pallet == "assets" {
            guard let asset = assetID(args["assetId"] ?? args["asset_id"]) else { throw invalidDetail }
            guard asset == soraXorAssetID else { return nil }
        }
        let destination = args["to"] ?? (args["dest"] as? [String: Any])?["id"] ?? args["dest"]
        var value = args["amount"] ?? args["value"]
        if pallet == "assets", (args["assetId"] ?? args["asset_id"]) is String, let decimal = value as? String {
            guard let amount = SoraIndexedCall.amount(decimal: decimal) else { throw invalidDetail }
            value = amount.units
        }
        guard let movement = SoraMovement(from: args["from"] ?? detail.signer, to: destination, amount: value) else { throw invalidDetail }
        return movement
    }
}
