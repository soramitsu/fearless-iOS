import BigInt
import Foundation
import WalletCore

/// Catalogued SPL mint and associated accounts used to verify balances and history.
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
}

extension NetworkServices {
    /// Re-read balances and ownership at or after the account discovery slot.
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
        // Reserve two slots for the mint and associated token account.
        guard seen.count <= 98 else {
            throw WalletError.network("Too many Solana token accounts to verify in one request.")
        }
        return ([payment.source] + seen.sorted(), slot)
    }

    struct TokenSnapshot {
        let accounts: [String]
        let funds: Funds
    }

    func solanaTokenSnapshot(_ token: SolanaTokenPayment) async throws -> TokenSnapshot {
        let (addresses, slot) = try await solanaOwnedTokenAccounts(token)
        let rows = try await accountData([token.mint] + addresses, length: 165, minContextSlot: slot)
        try token.verifyMint(rows[token.mint])
        var total = BigUInt(0)
        var free = BigUInt(0)
        var accounts: [String] = []
        for address in addresses {
            let balance = try token.balance(rows[address], owner: token.sender)
            guard balance.exists else {
                if address == token.source { continue }
                throw WalletError.network("Solana token accounts changed. Refresh the balance.")
            }
            total += balance.total
            free += balance.free
            accounts.append(address)
        }
        guard total <= BigUInt(UInt64.max) else { throw WalletError.network("Invalid SPL balance.") }
        let funds = Funds(free: free, total: total, transferable: free, minimum: 0, exists: !accounts.isEmpty)
        return TokenSnapshot(accounts: accounts, funds: funds)
    }

    func solanaTokenFunds(_ asset: AssetID, owner: String) async throws -> Funds {
        let token = try SolanaTokenPayment(asset: asset, sender: owner, recipient: owner)
        return try await solanaTokenSnapshot(token).funds
    }
}
