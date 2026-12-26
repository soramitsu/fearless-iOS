import BigInt
import Foundation
import WalletCore

/// Wallet payments can debit several verified accounts of one catalogued SPL mint.
struct SolanaTokenPayment {
    let mint: String
    let decimals: UInt8
    let source: String
    let destination: String
    let sender: String
    let recipient: String

    init(asset: AssetID, sender: String, recipient: String) throws {
        guard asset.chainID == .solanaMainnet, asset.key.hasPrefix("spl:"),
              let token = try Catalog.chain(asset.chainID).assets.first(where: { $0.key == asset.key }),
              let precision = UInt8(exactly: token.decimals) else { throw WalletError.unsupportedAsset }
        mint = String(asset.key.dropFirst(4))
        decimals = precision
        self.sender = sender
        self.recipient = recipient
        source = try SolanaSwapPlan.associated(sender, mint: mint, token: SolanaPrograms.token)
        destination = try SolanaSwapPlan.associated(recipient, mint: mint, token: SolanaPrograms.token)
    }

    func verifyMint(_ row: SolanaChainAccount?) throws {
        guard let row, !row.executable, row.program == SolanaPrograms.token,
              row.space == 82, row.bytes.count == 82, row.bytes[44] == decimals, row.bytes[45] == 1
        else { throw WalletError.unsupportedAsset }
    }

    func balance(_ row: SolanaChainAccount?, owner: String) throws -> Funds {
        guard let row else { return Funds(free: 0, total: 0, transferable: 0, minimum: 0, exists: false) }
        guard !row.executable, row.program == SolanaPrograms.token, row.space == 165, row.bytes.count == 165,
              row.key(at: 0) == mint, row.key(at: 32) == owner, [1, 2].contains(row.bytes[108]),
              row.bytes[109..<113].allSatisfy({ $0 == 0 }) else {
            throw WalletError.network("The Solana token account does not match its owner and mint.")
        }
        let value = BigUInt(Data(row.bytes[64..<72].reversed()))
        let free: BigUInt = row.bytes[108] == 1 ? value : 0
        return Funds(free: free, total: value, transferable: free, minimum: 0, exists: true)
    }

    func message(amount: UInt64, blockhash: String, create: Bool, plan: SolanaTokenPlan? = nil) throws -> Data {
        let funding = try plan ?? SolanaTokenPlan(
            holdings: [.init(address: source, units: amount)], associated: source, amount: amount
        )
        guard funding.total == amount else { throw WalletError.transferRejected("Review the Solana amount again.") }
        let debits = funding.debits
        let target = UInt8(debits.count + 1)
        let mintIndex = target + 1
        let program = target + 2
        var keys = [sender] + debits.map(\.address) + [destination, mint, SolanaPrograms.token]
        if create { keys += [recipient, SolanaPrograms.system, SolanaPrograms.associated] }
        guard Set(keys).count == keys.count, let hash = SolanaWire.decode(blockhash) else {
            throw WalletError.invalidAddress("Invalid Solana payment accounts or blockhash.")
        }
        var result = Data([1, 0, create ? 5 : 2, UInt8(keys.count)])
        for key in keys {
            guard let bytes = SolanaWire.decode(key) else { throw WalletError.unsupportedAsset }
            result.append(bytes)
        }
        result.append(hash)
        result.append(UInt8(debits.count) + (create ? 1 : 0))
        if create {
            // CreateIdempotent(payer, destination, owner, mint, system, token)
            result.append(contentsOf: [program + 3, 6, 0, target, program + 1, mintIndex, program + 2, program, 1, 1])
        }
        for (index, debit) in debits.enumerated() {
            // TransferChecked(source, mint, destination, authority)
            result.append(contentsOf: [program, 4, UInt8(index + 1), mintIndex, target, 0, 10, 12])
            var units = debit.units.littleEndian
            withUnsafeBytes(of: &units) { result.append(contentsOf: $0) }
            result.append(decimals)
        }
        guard result.count + 65 <= 1232 else { throw WalletError.unsupportedAsset }
        return result
    }
}

extension NetworkServices {
    /// Only discover addresses here. Read the actual balances and ownership together
    /// with the mint and destination in a single getMultipleAccounts response.
    private func solanaOwnedTokenAccounts(
        _ payment: SolanaTokenPayment
    ) async throws -> (addresses: [String], slot: UInt64) {
        let options: [String: Any] = [
            "encoding": "base64", "commitment": "confirmed", "dataSlice": ["offset": 0, "length": 0]
        ]
        let result = try await rpc(
            .solanaMainnet, "getTokenAccountsByOwner", [payment.sender, ["mint": payment.mint], options]
        ) as? [String: Any]
        guard let rows = result?["value"] as? [[String: Any]] else {
            throw WalletError.network("Could not read Solana token accounts.")
        }
        let slot = try Self.solanaInteger((result?["context"] as? [String: Any])?["slot"])
        var seen = Set<String>()
        for row in rows {
            guard let key = row["pubkey"] as? String, SolanaWire.decode(key) != nil,
                  key != payment.sender, key != payment.mint, seen.insert(key).inserted,
                  let account = row["account"] as? [String: Any],
                  account["owner"] as? String == SolanaPrograms.token else {
                throw WalletError.network("Invalid Solana token account list.")
            }
        }
        seen.remove(payment.source)
        // Reserve four slots for the mint, ATA, destination and recipient.
        guard seen.count <= 96 else {
            throw WalletError.network("Too many Solana token accounts to verify in one request.")
        }
        return ([payment.source] + seen.sorted(), slot)
    }

    struct TokenSnapshot {
        let holdings: [SolanaTokenPlan.Amount]
        let funds: Funds
        let rows: [String: SolanaChainAccount]
    }

    func solanaTokenSnapshot(
        _ payment: SolanaTokenPayment, forPayment: Bool
    ) async throws -> TokenSnapshot {
        let (addresses, slot) = try await solanaOwnedTokenAccounts(payment)
        var keys = [payment.mint, payment.source]
        if forPayment { keys += [payment.destination, payment.recipient] }
        keys.append(contentsOf: addresses.dropFirst())
        guard Set(keys).count == keys.count else {
            throw WalletError.invalidAddress("Invalid Solana payment accounts.")
        }
        // A second node can lag behind the one that listed the token accounts.
        let rows = try await accountData(keys, length: 165, minContextSlot: slot)
        try payment.verifyMint(rows[payment.mint])
        var total = BigUInt(0)
        var free = BigUInt(0)
        var holdings: [SolanaTokenPlan.Amount] = []
        for address in addresses {
            let balance = try payment.balance(rows[address], owner: payment.sender)
            guard balance.exists else {
                if address == payment.source { continue }
                throw WalletError.network("Solana token accounts changed. Refresh the balance.")
            }
            total += balance.total
            free += balance.free
            guard let units = UInt64(exactly: balance.transferable) else { throw WalletError.unsupportedAsset }
            holdings.append(.init(address: address, units: units))
        }
        guard total <= BigUInt(UInt64.max) else { throw WalletError.network("Invalid SPL balance.") }
        let largest = holdings.map(\.units).sorted(by: >).prefix(SolanaTokenPlan.limit)
        let funds = Funds(
            free: free, total: total, transferable: BigUInt(largest.reduce(0, +)), minimum: 0, exists: !holdings.isEmpty
        )
        return TokenSnapshot(holdings: holdings, funds: funds, rows: rows)
    }

    func solanaTokenFunds(_ asset: AssetID, owner: String) async throws -> Funds {
        let payment = try SolanaTokenPayment(asset: asset, sender: owner, recipient: owner)
        return try await solanaTokenSnapshot(payment, forPayment: false).funds
    }

    func solanaTokenQuote(_ asset: AssetID, sender: String, recipient: String, amount: UInt64) async throws -> Quote {
        let payment = try SolanaTokenPayment(asset: asset, sender: sender, recipient: recipient)
        let snapshot = try await solanaTokenSnapshot(payment, forPayment: true)
        let rows = snapshot.rows
        guard let plan = try? SolanaTokenPlan(
            holdings: snapshot.holdings, associated: payment.source, amount: amount
        ) else {
            throw WalletError.transferRejected("Check your available SPL token balance.")
        }
        guard SolanaTokenPayment.isWalletKey(recipient) else {
            throw WalletError.invalidAddress("Enter an on-curve Solana wallet address.")
        }
        if let wallet = rows[recipient] {
            guard !wallet.executable, wallet.program == SolanaPrograms.system, wallet.space == 0 else {
                throw WalletError.invalidAddress("Enter the recipient’s Solana wallet address.")
            }
        }
        let destination = try payment.balance(rows[payment.destination], owner: recipient)
        if destination.exists && rows[payment.destination]?.bytes[108] != 1 {
            throw WalletError.invalidAddress("The recipient’s token account is frozen.")
        }
        let deposit: UInt64 = destination.exists ? 0 : try await Self.solanaInteger(
            rpc(.solanaMainnet, "getMinimumBalanceForRentExemption", [165, ["commitment": "confirmed"]])
        )
        guard destination.exists || deposit > 0 else { throw WalletError.network("Missing Solana token account rent.") }
        return try await solanaMessageQuote(.solanaMainnet, sender: sender, deposit: deposit) { hash in
            try payment.message(amount: amount, blockhash: hash, create: !destination.exists, plan: plan)
        }
    }
}

extension SolanaTokenPayment {
    /// Require an ordinary wallet key even if the system account has already been funded.
    static func isWalletKey(_ address: String) -> Bool {
        guard var bytes = SolanaWire.decode(address) else { return false }
        bytes[31] &= 127
        let prime = (BigUInt(1) << 255) - 19
        let y = BigUInt(Data(bytes.reversed()))
        guard y > 1, y < prime - 1 else { return false }
        let d = BigUInt("37095705934669439343138083508754565189542113879843219016388785533085940283555")
        let square = y * y % prime
        let product = ((square + prime - 1) * (d * square + 1)) % prime
        return product.power((prime - 1) >> 1, modulus: prime) == 1
    }
}
