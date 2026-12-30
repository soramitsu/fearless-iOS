import Foundation

/// Adds the networks a wallet lacks when the user opens one of them. Call it only after the user
/// confirmed the PIN or biometrics: it reads the wallet's stored phrase or seed.
protocol UniversalWalletAccountEnrolling: AnyObject {
    /// Completes on the main queue with the wallet as stored. Fails with
    /// `AdoptionError.storedWalletSeedUnavailable` when no phrase or seed is stored for it.
    func addMissingAccounts(
        to wallet: MetaAccountModel,
        completion: @escaping (Result<MetaAccountModel, Error>) -> Void
    )
}

/// Makes the same accounts as the pass after an unlock (`ServiceCoordinator`). Both may run at once:
/// each adds only what the stored wallet still lacks.
final class UniversalWalletAccountEnroller: UniversalWalletAccountEnrolling {
    typealias Provision = (MetaAccountModel, UniversalWalletSecret) async throws -> MetaAccountModel

    private let walletSettings: SelectedWalletSettings
    private let secretProvider: UniversalWalletRootMnemonicProviding
    private let provision: Provision

    init(
        walletSettings: SelectedWalletSettings = .shared,
        secretProvider: UniversalWalletRootMnemonicProviding = KeychainUniversalWalletMnemonicProvider(),
        provision: @escaping Provision = {
            try await UniversalWalletAccountProvisioning.enrollingMissingAccounts(
                in: $0,
                root: $1,
                probe: UniversalWalletRemoteFundsProbe.makeDefault()
            )
        }
    ) {
        self.walletSettings = walletSettings
        self.secretProvider = secretProvider
        self.provision = provision
    }

    func addMissingAccounts(
        to wallet: MetaAccountModel,
        completion: @escaping (Result<MetaAccountModel, Error>) -> Void
    ) {
        Task.detached(priority: .userInitiated) { [walletSettings, secretProvider, provision] in
            do {
                guard let root = try secretProvider.rootSecret(for: wallet) else {
                    throw UniversalWalletStoredSeedAdopter.AdoptionError.storedWalletSeedUnavailable
                }
                let enrolled = try await provision(wallet, root)
                walletSettings.addMissingAccounts(from: enrolled, completion: completion)
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }
}
