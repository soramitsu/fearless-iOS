import Foundation
import SSFNetwork
import SoraKeystore

enum NomisAccountStatisticsFetcherError: Error {
    case badBaseURL
}

final class NomisAccountStatisticsFetcher {
    private let networkWorker: NetworkWorkerDefault
    private let signer: RequestSigner
    private let settings: SettingsManagerProtocol

    init(
        networkWorker: NetworkWorkerDefault,
        signer: RequestSigner,
        settings: SettingsManagerProtocol = SettingsManager.shared
    ) {
        self.networkWorker = networkWorker
        self.signer = signer
        self.settings = settings
    }
}

extension NomisAccountStatisticsFetcher: AccountStatisticsFetching {
    func subscribeForStatistics(
        address: String
    ) async throws -> AsyncThrowingStream<AccountStatisticsResponse, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let value = try await fetchStatistics(address: address) {
                        continuation.yield(value)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func fetchStatistics(address: String) async throws -> AccountStatisticsResponse? {
        // Check at the provider boundary so background views and scam checks
        // cannot disclose addresses after the user disables account scoring.
        guard settings.accountScoreEnabled == true else { return nil }
        try Task.checkCancellation()
        let request = try NomisAccountStatisticsRequest(
            baseURL: ApplicationConfig.shared.nomisAccountScoreURL,
            address: address,
            endpoint: "score"
        )
        request.signingType = .custom(signer: signer)
        request.decoderType = .codable(jsonDecoder: NomisJSONDecoder())
        return try await networkWorker.performRequest(with: request)
    }
}
