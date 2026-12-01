import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

struct PolkamarktDeepLinkRequested: EventProtocol {
    let marketId: String

    func accept(visitor: EventVisitorProtocol) {
        visitor.processPolkamarktDeepLinkRequested(event: self)
    }
}

final class PolkamarktDeepLinkHandler: URLHandlingServiceProtocol {
    private static let pendingKey = "polkamarkt.deep_link.pending_market_id"
    private let eventCenter: EventCenterProtocol
    private let userDefaults: UserDefaults

    init(
        eventCenter: EventCenterProtocol,
        userDefaults: UserDefaults = .standard
    ) {
        self.eventCenter = eventCenter
        self.userDefaults = userDefaults
    }

    func handle(url: URL) -> Bool {
        guard url.scheme?.lowercased() == "fearless",
              url.host?.lowercased() == "defi" else { return false }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 2,
              components[0].lowercased() == "polkamarkt",
              let id = BigUInt(components[1], radix: 10),
              id <= BigUInt(UInt32.max) else { return false }

        let marketId = id.description
        userDefaults.set(marketId, forKey: Self.pendingKey)
        eventCenter.notify(with: PolkamarktDeepLinkRequested(marketId: marketId))
        return true
    }

    static func consumePending(userDefaults: UserDefaults = .standard) -> String? {
        guard let marketId = userDefaults.string(forKey: pendingKey) else { return nil }
        userDefaults.removeObject(forKey: pendingKey)
        return marketId
    }
}
