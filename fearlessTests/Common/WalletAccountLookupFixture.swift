import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class WalletAccountLookupSubject: AccountFetching {}

@MainActor
final class WalletAccountLookupFixture {
    let subject = WalletAccountLookupSubject()
    let repository = WalletAccountLookupRepository()
    let manager = BalanceOperationProbe()
    let chain = SendPresenterFixture.chainAsset(chainId: "lookup-chain", symbol: "TOK", precision: 2).chain
    var erased: AnyDataProviderRepository<MetaAccountModel> { AnyDataProviderRepository(repository) }

    func complete(_ result: Result<[MetaAccountModel], Error>?) async throws {
        let operation = try XCTUnwrap(manager.batches.last?.first as? BaseOperation<[MetaAccountModel]>)
        let completion = try XCTUnwrap(operation.completionBlock)
        operation.completionBlock = nil
        operation.result = result
        completion()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func address(_ wallet: MetaAccountModel) throws -> String {
        try XCTUnwrap(wallet.fetch(for: chain.accountRequest())?.toAddress())
    }

    func account(chainId: String = "other-chain", seed: UInt8 = 0x33) -> ChainAccountModel {
        ChainAccountModel(
            chainId: chainId,
            accountId: Data(repeating: seed, count: 32),
            publicKey: Data(repeating: seed, count: 32),
            cryptoType: 0,
            ethereumBased: false
        )
    }
}

final class WalletAccountLookupRepository: DataProviderRepositoryProtocol {
    typealias Model = MetaAccountModel
    func fetchAllOperation(with _: RepositoryFetchOptions) -> BaseOperation<[MetaAccountModel]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: @escaping () throws -> [String],
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[MetaAccountModel]> {
        ClosureOperation { [] }
    }

    func fetchOperation(
        by _: @escaping () throws -> String,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<MetaAccountModel?> {
        ClosureOperation { nil }
    }

    func fetchOperation(
        by _: RepositorySliceRequest,
        options _: RepositoryFetchOptions
    ) -> BaseOperation<[MetaAccountModel]> {
        ClosureOperation { [] }
    }

    func saveOperation(
        _: @escaping () throws -> [MetaAccountModel],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation {}
    }

    func saveBatchOperation(
        _: @escaping () throws -> [MetaAccountModel],
        _: @escaping () throws -> [String]
    ) -> BaseOperation<Void> {
        ClosureOperation {}
    }

    func replaceOperation(_: @escaping () throws -> [MetaAccountModel]) -> BaseOperation<Void> { ClosureOperation {}
    }

    func fetchCountOperation() -> BaseOperation<Int> { ClosureOperation { 0 } }
    func deleteAllOperation() -> BaseOperation<Void> { ClosureOperation {} }
}
