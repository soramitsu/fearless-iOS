@testable import fearless
import Foundation
import SSFModels

final class PoolMainBalanceProbe: AccountInfoSubscriptionAdapterProtocol {
    var subscriptions: [[ChainAsset]] = []
    weak var latestHandler: AccountInfoSubscriptionAdapterHandler?
    var retainedHandlers: [AccountInfoSubscriptionAdapterHandler] = []
    var retainHandlers = false
    var unsubscribed: [ChainAssetId] = []
    func subscribe(
        chainAsset: ChainAsset,
        accountId _: Data,
        handler: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {
        subscriptions.append([chainAsset]); latestHandler = handler
        if let handler, retainHandlers { retainedHandlers.append(handler) }
    }

    func subscribe(
        chainsAssets: [ChainAsset],
        handler: AccountInfoSubscriptionAdapterHandler?,
        deliveryOn _: DispatchQueue?,
        notifyJustWhenUpdated _: Bool
    ) {
        subscriptions.append(chainsAssets); latestHandler = handler
    }

    func reset() {}
    func unsubscribe(chainAsset: ChainAsset) { unsubscribed.append(chainAsset.chainAssetId) }
    func update(wallet _: MetaAccountModel) {}
}
