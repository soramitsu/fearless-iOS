import BigInt
import Foundation
import SSFModels
import SSFUtils

struct StakingPoolCreateData {
    let poolId: UInt32
    let poolName: String
    let amount: Decimal
    let depositor: MetaAccountModel
    let root: MetaAccountModel
    let nominator: MetaAccountModel
    let bouncer: MetaAccountModel
    let chainAsset: ChainAsset
}

/// The depositor signs the complete atomic creation, metadata, and role assignment transaction.
struct StakingPoolCreateCallPlan {
    let amount: BigUInt
    let poolId: UInt32
    let metadata: Data
    let depositor: AccountId
    let root: AccountId
    let nominator: AccountId
    let bouncer: AccountId

    var roles: StakingPoolRoles {
        StakingPoolRoles(depositor: depositor, root: root, nominator: nominator, bouncer: bouncer)
    }

    init?(amount: BigUInt, poolId: UInt32, poolName: String, roles: StakingPoolRoles) {
        guard let root = roles.root, let nominator = roles.nominator, let bouncer = roles.bouncer,
              let metadata = poolName.data(using: .ascii) else { return nil }
        self.amount = amount
        self.poolId = poolId
        self.metadata = metadata
        depositor = roles.depositor
        self.root = root
        self.nominator = nominator
        self.bouncer = bouncer
    }

    var feeReuseIdentifier: String {
        [String(poolId), String(amount), metadata.toHex(), depositor.toHex(),
         root.toHex(), nominator.toHex(), bouncer.toHex()]
            .joined(separator: ":")
    }

    func builder(using factory: SubstrateCallFactoryProtocol) -> ExtrinsicBuilderClosure {
        { builder in
            // The signer must still hold metadata permission before transferring the root role.
            let create = try factory.createPool(
                amount: amount, root: .accoundId(depositor),
                nominator: .accoundId(nominator), bouncer: .accoundId(bouncer)
            )
            let metadataCall = factory.setPoolMetadata(poolId: String(poolId), metadata: metadata)
            let prepared = try builder.with(shouldUseAtomicBatch: true)
                .adding(call: create).adding(call: metadataCall)
            guard root != depositor else { return prepared }
            return try prepared
                .adding(call: factory.nominationPoolUpdateRoles(poolId: String(poolId), roles: roles))
        }
    }
}

extension StakingPoolCreateData {
    var roles: StakingPoolRoles? {
        let request = chainAsset.chain.accountRequest()
        guard let depositor = depositor.fetch(for: request)?.accountId,
              let root = root.fetch(for: request)?.accountId,
              let nominator = nominator.fetch(for: request)?.accountId,
              let bouncer = bouncer.fetch(for: request)?.accountId else { return nil }
        return StakingPoolRoles(depositor: depositor, root: root, nominator: nominator, bouncer: bouncer)
    }

    var callPlan: StakingPoolCreateCallPlan? {
        guard let amount = amount.toSubstrateAmount(precision: Int16(chainAsset.asset.precision)),
              let roles = roles else { return nil }
        return StakingPoolCreateCallPlan(amount: amount, poolId: poolId, poolName: poolName, roles: roles)
    }
}
