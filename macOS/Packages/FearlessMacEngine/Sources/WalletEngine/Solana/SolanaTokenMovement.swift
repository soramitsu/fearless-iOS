import CoreFoundation
import Foundation

/// One checked payment can debit several token accounts. Both Apple clients
/// use the same finalized balance evidence before presenting it as one row.
struct SolanaTokenMovement {
    typealias Record = [String: Any]

    let sender: String
    let recipient: String
    let sources: Set<String>
    let destination: String
    let debit: UInt64
    let credit: UInt64

    struct Asset {
        let mint: String
        let program: String
        let decimals: UInt64
        let allowsWithheldFee: Bool
    }

    private struct Balance: Equatable {
        let owner: String
        let units: UInt64
    }

    static func verified(
        actions: [Record],
        accounts: [Record],
        meta: Record,
        asset: Asset,
        associatedProgram: String,
        instructionOffset: Int = 0
    ) -> SolanaTokenMovement? {
        let keys = accounts.compactMap { $0["pubkey"] as? String }
        guard meta["err"] is NSNull, keys.count == accounts.count, Set(keys).count == keys.count,
              let sender = keys.first, accounts.enumerated().allSatisfy({ index, account in
                  guard let flag = account["signer"] as? NSNumber,
                        CFGetTypeID(flag) == CFBooleanGetTypeID() else { return false }
                  return flag.boolValue == (index == 0)
              }),
              let before = balances(meta["preTokenBalances"], keys: keys, asset: asset),
              let after = balances(meta["postTokenBalances"], keys: keys, asset: asset) else { return nil }
        let creates = actions.first?["programId"] as? String == associatedProgram
        let transfers = actions.dropFirst(creates ? 1 : 0)
        guard (1 ... 16).contains(transfers.count),
              let destination = info(transfers.first)?["destination"] as? String,
              let output = after[destination], output.owner != sender,
              before[destination]?.owner == output.owner || (creates && before[destination] == nil),
              let target = keys.firstIndex(of: destination),
              costsMatch(meta, count: keys.count, destination: target, creates: before[destination] == nil),
              innerActionsMatch(
                  meta, creationIndex: creates ? instructionOffset : nil, destination: destination,
                  owners: (sender, output.owner), asset: asset
              ) else { return nil }
        if creates {
            guard validCreation(
                actions.first, destination: destination, sender: sender, owner: output.owner, asset: asset
            ) else { return nil }
        }
        var sources: Set<String> = []
        var debit: UInt64 = 0
        for action in transfers {
            guard let fields = info(action), action["programId"] as? String == asset.program,
                  fields["mint"] as? String == asset.mint, fields["authority"] as? String == sender,
                  fields["destination"] as? String == destination, let source = fields["source"] as? String,
                  sources.insert(source).inserted, source != destination,
                  let value = units(fields["tokenAmount"], asset: asset), value > 0,
                  let old = before[source], let new = after[source], old.owner == sender, new.owner == sender,
                  old.units >= new.units, old.units - new.units == value,
                  value <= UInt64.max - debit else { return nil }
            debit += value
        }
        let initial = before[destination]?.units ?? 0
        guard after.count == sources.count + 1, before.count == sources.count + (before[destination] == nil ? 0 : 1),
              output.units > initial else { return nil }
        let credit = output.units - initial
        guard credit == debit || (asset.allowsWithheldFee && credit < debit) else { return nil }
        return SolanaTokenMovement(
            sender: sender, recipient: output.owner, sources: sources,
            destination: destination, debit: debit, credit: credit
        )
    }

    /// The only allowed SOL movement is the network fee and rent for the new ATA.
    private static func costsMatch(
        _ meta: Record, count: Int, destination: Int, creates: Bool
    ) -> Bool {
        guard let fee = unsigned(meta["fee"]), destination != 0,
              let pre = meta["preBalances"] as? [Any], let post = meta["postBalances"] as? [Any],
              pre.count == count, post.count == count,
              let start = unsigned(pre[0]), let end = unsigned(post[0]), start >= end, start - end >= fee else {
            return false
        }
        let rent = start - end - fee
        guard creates || rent == 0 else { return false }
        for index in 1 ..< count {
            guard let old = unsigned(pre[index]), let new = unsigned(post[index]),
                  old <= new, new - old == (index == destination ? rent : 0) else { return false }
        }
        return true
    }

    private static func innerActionsMatch(
        _ meta: Record, creationIndex: Int?, destination: String, owners: (String, String), asset: Asset
    ) -> Bool {
        let (sender, owner) = owners
        guard let groups = meta["innerInstructions"] as? [Record] else { return false }
        if groups.isEmpty {
            return true
        }
        guard let creationIndex, groups.count == 1, unsigned(groups[0]["index"]) == UInt64(creationIndex),
              let instructions = groups[0]["instructions"] as? [Record] else { return false }
        return instructions.allSatisfy { action in
            guard let parsed = action["parsed"] as? Record, let fields = parsed["info"] as? Record,
                  let program = action["programId"] as? String else { return false }
            switch parsed["type"] as? String {
            case "getAccountDataSize":
                return program == asset.program && fields["mint"] as? String == asset.mint
            case "initializeImmutableOwner":
                return program == asset.program && fields["account"] as? String == destination
            case "initializeAccount3":
                return program == asset.program && fields["account"] as? String == destination &&
                    fields["mint"] as? String == asset.mint && fields["owner"] as? String == owner
            case "createAccount":
                return program == "11111111111111111111111111111111" && fields["source"] as? String == sender &&
                    fields["newAccount"] as? String == destination && fields["owner"] as? String == asset.program
            default:
                return false
            }
        }
    }

    private static func info(_ action: Record?) -> Record? {
        guard let parsed = action?["parsed"] as? Record,
              ["transferChecked", "transferCheckedWithFee"].contains(parsed["type"] as? String) else { return nil }
        return parsed["info"] as? Record
    }

    private static func validCreation(
        _ action: Record?, destination: String, sender: String, owner: String, asset: Asset
    ) -> Bool {
        guard let parsed = action?["parsed"] as? Record, let kind = parsed["type"] as? String,
              ["create", "createIdempotent"].contains(kind), let fields = parsed["info"] as? Record,
              fields["account"] as? String == destination, fields["wallet"] as? String == owner,
              fields["mint"] as? String == asset.mint else { return false }
        return fields["tokenProgram"] as? String == asset.program && fields["source"] as? String == sender &&
            fields["systemProgram"] as? String == "11111111111111111111111111111111"
    }

    private static func balances(_ raw: Any?, keys: [String], asset: Asset) -> [String: Balance]? {
        guard let rows = raw as? [Record], rows.count <= 17 else { return nil }
        var result: [String: Balance] = [:]
        for row in rows {
            guard let index = unsigned(row["accountIndex"]), index < UInt64(keys.count),
                  let owner = row["owner"] as? String, row["programId"] as? String == asset.program,
                  row["mint"] as? String == asset.mint, let value = units(row["uiTokenAmount"], asset: asset),
                  result[keys[Int(index)]] == nil else { return nil }
            result[keys[Int(index)]] = Balance(owner: owner, units: value)
        }
        return result
    }

    private static func units(_ raw: Any?, asset: Asset) -> UInt64? {
        guard let amount = raw as? Record, unsigned(amount["decimals"]) == asset.decimals,
              let text = amount["amount"] as? String, let number = UInt64(text),
              String(number) == text else { return nil }
        return number
    }

    private static func unsigned(_ raw: Any?) -> UInt64? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return UInt64(value.stringValue)
    }
}
