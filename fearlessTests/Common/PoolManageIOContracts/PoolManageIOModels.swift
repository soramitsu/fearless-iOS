import BigInt
import SSFModels
@testable import fearless

enum PoolManageIOModels {
    static let account = Data(repeating: 7, count: 32)
    static func wallet(hasAccount: Bool = true) -> MetaAccountModel {
        MetaAccountModel(
            metaId: "pool-io-wallet", name: "Fixture wallet",
            substrateAccountId: hasAccount ? account : nil, substrateCryptoType: 0,
            substratePublicKey: hasAccount ? Data(repeating: 8, count: 32) : nil,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil,
            assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
    }

    static func member(pool: UInt32 = 17) throws -> StakingPoolMember {
        let json = """
        {"poolId":"\(pool)","points":"1234","lastRecordedRewardCounter":"19","unbondingEras":[]}
        """
        return try JSONDecoder().decode(StakingPoolMember.self, from: Data(json.utf8))
    }

    static func pool(_ id: String = "17") throws -> StakingPool {
        let info = try JSONDecoder().decode(StakingPoolInfo.self, from: JSONSerialization.data(withJSONObject: [
            "points": "3000", "state": ["Open"], "memberCounter": "2",
            "roles": ["depositor": account.base64EncodedString(), "root": account.base64EncodedString()]
        ]))
        return StakingPool(id: id, info: info, name: "Pool \(id)")
    }

    static func rewards(_ amount: String = "3") throws -> StakingPoolRewards {
        let json = """
        {"lastRecordedRewardCounter":"19","lastRecordedTotalPayouts":"27","totalRewardsClaimed":"\(amount)"}
        """
        return try JSONDecoder().decode(StakingPoolRewards.self, from: Data(json.utf8))
    }

    static func nomination(_ era: UInt32 = 5) throws -> Nomination {
        try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: [
            "targets": [Data(repeating: 2, count: 32).base64EncodedString()], "submittedIn": String(era)
        ]))
    }
}
