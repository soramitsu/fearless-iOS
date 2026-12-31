import Foundation
import SSFModels
import XCTest
@testable import fearless

final class ReviewedPoolBalanceProbe: AccountInfoRemoteService {
    var values: [ChainAssetId: AccountInfo?] = [:]
    var failure: Error?
    var reads: [(ChainModel.Id, MetaAccountId)] = []
    var onRead: ((Int) -> Void)?
    func fetchAccountInfos(for chain: ChainModel, wallet: MetaAccountModel) async throws -> [ChainAssetId: AccountInfo?] {
        reads.append((chain.chainId, wallet.metaId)); onRead?(reads.count)
        if let failure {
            throw failure
        }
        return values
    }

    func fetchAccountInfo(for _: ChainAsset, wallet _: MetaAccountModel) async throws -> AccountInfo? {
        XCTFail("Review must fetch the exact chain balance set"); throw ReviewedPoolFixtureError.remote
    }
}

final class ReviewedPoolKeychainProbe: KeystoreProtocolStub, @unchecked Sendable {
    var available = true
    var tags: [String] = []
    override func checkKey(for tag: String) throws -> Bool {
        tags.append(tag); return available
    }

    override func fetchKey(for _: String) throws -> Data {
        XCTFail("Authorization probes must never read signing material"); throw ReviewedPoolFixtureError.signing
    }
}
