import Foundation

/// A service that names a wallet's token accounts when no node does. Only the ADDRESSES are taken from it. Owner, mint,
/// program and amount always come from a node that proved the cluster's genesis hash, and nothing is ever simulated,
/// signed for or broadcast through it.
protocol SolanaTokenListingService {
    /// Names the service in the record of refusals.
    var endpoint: String { get }
    /// Whether an account that it doesn't name does not exist.
    var isComplete: Bool { get }
    func tokenAccounts(owner: String, transport: UniversalWalletHTTPTransport) async throws -> [String]
}

enum SolanaTokenListingError: Error, Equatable {
    case refused
    case malformed
    /// An empty answer from a service that leaves accounts out says nothing.
    case nothingListed
    /// The list names an account that a node does not confirm as this wallet's token account.
    case unconfirmedAccount
    /// Nobody named the wallet's token accounts.
    case unavailable
}

/// MoltNode (moltnode.ag): JSON-RPC without a key, 2,000 requests a day for each address (checked 2026-12-31).
struct MoltNodeTokenListing: SolanaTokenListingService {
    let endpoint = "https://moltnode.ag/solana"
    let isComplete = true

    func tokenAccounts(owner: String, transport: UniversalWalletHTTPTransport) async throws -> [String] {
        var accounts: [String] = []
        for (index, program) in [SolanaTokenProgram.splToken, .token2022].enumerated() {
            var request = try SolanaTokenListing.request(endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "id": index + 1, "jsonrpc": "2.0", "method": "getTokenAccountsByOwner",
                "params": [
                    owner, ["programId": program.programAddress],
                    ["commitment": "confirmed", "encoding": "base64", "dataSlice": ["offset": 0, "length": 0]]
                ] as [Any]
            ] as [String: Any])
            guard let object = try await SolanaTokenListing.object(request, transport: transport) else {
                throw SolanaTokenListingError.malformed
            }
            if let error = object["error"], !(error is NSNull) { throw SolanaTokenListingError.refused }
            guard (object["id"] as? NSNumber)?.intValue == index + 1,
                  let result = object["result"] as? [String: Any], let rows = result["value"] as? [Any] else {
                throw SolanaTokenListingError.malformed
            }
            accounts += try rows.map { row in
                guard let address = (row as? [String: Any])?["pubkey"] as? String else {
                    throw SolanaTokenListingError.malformed
                }
                return address
            }
        }
        return accounts
    }
}

/// Jupiter's holdings (api.jup.ag): no key, one request every two seconds for each address. It leaves out NFT-style
/// tokens (checked 2026-12-31).
struct JupiterTokenListing: SolanaTokenListingService {
    let endpoint = "https://api.jup.ag/ultra/v1/holdings"
    let isComplete = false

    func tokenAccounts(owner: String, transport: UniversalWalletHTTPTransport) async throws -> [String] {
        let request = try SolanaTokenListing.request(endpoint + "/" + owner)
        guard let object = try await SolanaTokenListing.object(request, transport: transport),
              let tokens = object["tokens"] as? [String: Any] else { throw SolanaTokenListingError.malformed }
        let accounts = try tokens.values.flatMap { rows -> [String] in
            guard let rows = rows as? [[String: Any]] else { throw SolanaTokenListingError.malformed }
            return try rows.map { row in
                guard let address = row["account"] as? String else { throw SolanaTokenListingError.malformed }
                return address
            }
        }
        guard !accounts.isEmpty else { throw SolanaTokenListingError.nothingListed }
        return accounts
    }
}

/// The token accounts that each wallet was last seen to hold: public addresses and mints, no amounts. They are read
/// straight from a node when nobody lists the wallet's accounts.
final class SolanaTokenAccountBook {
    static let shared = SolanaTokenAccountBook(userDefaults: .standard)
    static let maximumAccounts = 500
    private static let key = "solana.token.accounts.v1"

    private let userDefaults: UserDefaults?
    private let lock = NSLock()
    private var memory: [String: [String: String]] = [:]

    /// Without `userDefaults` the addresses are kept in memory only.
    init(userDefaults: UserDefaults? = nil) {
        self.userDefaults = userDefaults
    }

    /// The mint of each account.
    func accounts(owner: String) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return stored()[owner] ?? [:]
    }

    func save(_ accounts: [SolanaParsedTokenAccount], owner: String) {
        lock.lock()
        defer { lock.unlock() }
        // Accounts that hold something come first, so a wallet full of empty ones keeps those that matter.
        let kept = accounts.filter { $0.owner == owner && !$0.isNative }
            .sorted { ($0.amount == "0" ? 1 : 0, $0.address) < ($1.amount == "0" ? 1 : 0, $1.address) }
            .prefix(Self.maximumAccounts)
        var all = stored()
        all[owner] = Dictionary(kept.map { ($0.address, $0.mint) }, uniquingKeysWith: { first, _ in first })
        memory = all
        userDefaults?.set(all, forKey: Self.key)
    }

    private func stored() -> [String: [String: String]] {
        guard let userDefaults else { return memory }
        return userDefaults.dictionary(forKey: Self.key) as? [String: [String: String]] ?? [:]
    }
}

/// Finds a wallet's token accounts: from the nodes, then from the services above. One that refuses is asked last for a
/// while and never dropped.
final class SolanaTokenListing {
    static let mainnet = SolanaTokenListing(
        services: [MoltNodeTokenListing(), JupiterTokenListing()],
        health: .solanaTokenListing,
        book: .shared
    )
    /// How long a service's list is used before it is asked again. The amounts are read from a node every time.
    static let maximumListAge: TimeInterval = 120
    static let maximumAccounts = 1000
    /// USDC and USDT: their associated accounts are read even when nobody lists the wallet's accounts.
    static let appMints = [
        "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v", "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"
    ]
    private static let nodes = "nodes"

    struct Holdings {
        let accounts: [SolanaParsedTokenAccount]
        /// The mints that were read, when the list may leave others out; nil when it leaves none out.
        let readMints: Set<String>?
    }

    private struct List {
        let endpoint: String
        let accounts: [String]
        let date: Date
    }

    private let services: [SolanaTokenListingService]
    private let transport: UniversalWalletHTTPTransport
    private let health: UniversalWalletEndpointHealth
    private let book: SolanaTokenAccountBook
    private let now: () -> Date
    private let lock = NSLock()
    private var lists: [String: List] = [:]
    /// Services that asked the app to wait, and until when.
    private var pauses: [String: Date] = [:]

    init(
        services: [SolanaTokenListingService] = [],
        transport: UniversalWalletHTTPTransport = URLSessionUniversalWalletHTTPTransport(),
        health: UniversalWalletEndpointHealth = UniversalWalletEndpointHealth(),
        book: SolanaTokenAccountBook = SolanaTokenAccountBook(),
        now: @escaping () -> Date = Date.init
    ) {
        self.services = services
        self.transport = transport
        self.health = health
        self.book = book
        self.now = now
    }

    /// Every token account of `owner`, or an error: never a part of them without saying so.
    func holdings(
        owner: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        client: SolanaRpcClientProtocol,
        rpcURL: String?
    ) async throws -> Holdings {
        // The services know the mainnet only.
        let usable = network.genesisHash == UniversalWalletRegistry.solanaMainnet.genesisHash ? services : []
        let names = [Self.nodes] + usable.map(\.endpoint)
        let available = health.available(names)
        var firstError: Error?

        for name in available + names.filter({ !available.contains($0) }) {
            // Asked last is still asked, except within the time that a service itself set.
            if isPaused(name) { continue }
            do {
                let holdings: Holdings
                if let service = usable.first(where: { $0.endpoint == name }) {
                    holdings = try await read(service, owner: owner, client: client, rpcURL: rpcURL)
                } else {
                    var accounts: [SolanaParsedTokenAccount] = []
                    for program in [SolanaTokenProgram.splToken, .token2022] {
                        accounts += try await client.tokenAccountsByOwner(
                            owner: owner, programId: program.programAddress, commitment: .confirmed, rpcURL: rpcURL
                        )
                    }
                    holdings = Holdings(accounts: accounts, readMints: nil)
                }
                health.markSuccess(name)
                book.save(holdings.accounts, owner: owner)
                return holdings
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                if !Self.isOffline(error) {
                    health.markFailure(name, retryAfter: Self.retryAfter(error))
                    if name != Self.nodes, case let UniversalWalletHTTPTransportError.rateLimited(_, delay) = error {
                        pause(name, for: delay ?? UniversalWalletEndpointHealth.initialBackoff)
                    }
                }
                // The nodes' own answer says most about what is wrong.
                firstError = name == Self.nodes ? error : firstError ?? error
            }
        }
        throw firstError ?? SolanaTokenListingError.unavailable
    }

    /// Without a list, the accounts whose addresses are known: those the wallet held before, and the associated accounts
    /// of the app's own tokens and of `mint`. An account that is missing here proves nothing about the others.
    func knownHoldings(
        owner: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        mint: String?,
        client: SolanaRpcClientProtocol,
        rpcURL: String?
    ) async throws -> [SolanaParsedTokenAccount] {
        var addresses = Set(book.accounts(owner: owner).filter { mint == nil || $0.value == mint }.keys)
        let isMainnet = network.genesisHash == UniversalWalletRegistry.solanaMainnet.genesisHash
        for token in mint.map({ [$0] }) ?? (isMainnet ? Self.appMints : []) {
            addresses.formUnion(try Self.associatedAccounts(owner: owner, mint: token))
        }
        return try await read(addresses.sorted(), client: client, rpcURL: rpcURL).compactMap { reading in
            guard case let .token(account) = reading, account.owner == owner, mint == nil || account.mint == mint else {
                return nil
            }
            return account
        }
    }

    private func read(
        _ service: SolanaTokenListingService, owner: String, client: SolanaRpcClientProtocol, rpcURL: String?
    ) async throws -> Holdings {
        if let kept = recentList(of: service, owner: owner) {
            do {
                return try await confirm(kept, from: service, owner: owner, client: client, rpcURL: rpcURL)
            } catch SolanaTokenListingError.unconfirmedAccount {
                // An account closed since the service named it: ask for a new list.
            }
        }
        let listed = try await service.tokenAccounts(owner: owner, transport: transport)
            .map(SolanaRpcRoutes.normalizePublicKey)
        let accounts = Array(Set(listed)).sorted()
        guard accounts.count <= Self.maximumAccounts else { throw SolanaTokenListingError.malformed }
        let holdings = try await confirm(accounts, from: service, owner: owner, client: client, rpcURL: rpcURL)
        lock.lock()
        lists[owner] = List(endpoint: service.endpoint, accounts: accounts, date: now())
        lock.unlock()
        return holdings
    }

    /// Reads the listed accounts from a node. Each must be this wallet's token account: one that is not makes the whole
    /// list wrong. The accounts held before and those of the app's own tokens are read with them, listed or not.
    private func confirm(
        _ listed: [String], from service: SolanaTokenListingService, owner: String,
        client: SolanaRpcClientProtocol, rpcURL: String?
    ) async throws -> Holdings {
        let known = book.accounts(owner: owner)
        var others = Set(known.keys)
        for mint in Self.appMints {
            others.formUnion(try Self.associatedAccounts(owner: owner, mint: mint))
        }
        others.subtract(listed)

        let addresses = listed + others.sorted()
        let readings = try await read(addresses, client: client, rpcURL: rpcURL)
        var accounts: [SolanaParsedTokenAccount] = []
        for (index, reading) in readings.enumerated() {
            if case let .token(account) = reading, account.owner == owner {
                accounts.append(account)
            } else if index < listed.count, reading != .unreadable {
                throw SolanaTokenListingError.unconfirmedAccount
            }
        }
        return Holdings(
            accounts: accounts,
            readMints: service.isComplete ? nil : Set(accounts.map(\.mint)).union(known.values).union(Self.appMints)
        )
    }

    private func read(
        _ addresses: [String], client: SolanaRpcClientProtocol, rpcURL: String?
    ) async throws -> [SolanaTokenAccountReading] {
        guard !addresses.isEmpty else { return [] }
        let readings = try await client.tokenAccounts(addresses: addresses, commitment: .confirmed, rpcURL: rpcURL)
        guard readings.count == addresses.count else { throw SolanaRpcClientError.invalidTokenAccountsResponse }
        return readings
    }

    private func isPaused(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pauses[name].map { $0 > now() } ?? false
    }

    private func pause(_ name: String, for delay: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        pauses[name] = now().addingTimeInterval(delay)
    }

    private func recentList(of service: SolanaTokenListingService, owner: String) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        guard let list = lists[owner], list.endpoint == service.endpoint,
              (0 ..< Self.maximumListAge).contains(now().timeIntervalSince(list.date)) else { return nil }
        return list.accounts
    }

    private static func associatedAccounts(owner: String, mint: String) throws -> [String] {
        try [SolanaTokenProgram.splToken, .token2022].map {
            try SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
                walletAddress: owner, mintAddress: mint, tokenProgram: $0
            )
        }
    }

    static func request(_ address: String) throws -> URLRequest {
        guard let url = URL(string: address) else { throw SolanaTokenListingError.malformed }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func object(_ request: URLRequest, transport: UniversalWalletHTTPTransport) async throws -> [String: Any]? {
        try Task.checkCancellation()
        return try JSONSerialization.jsonObject(with: await transport.perform(request)) as? [String: Any]
    }

    private static func retryAfter(_ error: Error) -> TimeInterval? {
        guard case let UniversalWalletHTTPTransportError.rateLimited(_, retryAfter) = error else { return nil }
        return retryAfter
    }

    /// Nobody's refusal: the phone has no connection.
    private static func isOffline(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive].contains(code)
    }
}
