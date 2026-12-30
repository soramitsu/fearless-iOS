import Foundation
import RobinHood

struct StashItem: Codable, Equatable {
    let stash: String
    let controller: String
    let chainId: String?

    init(stash: String, controller: String, chainId: String? = nil) {
        self.stash = stash
        self.controller = controller
        self.chainId = chainId
    }

    // Namespace the existing cache columns without migrating or attributing old address-only rows to a
    // network. SS58 addresses and catalog chain IDs cannot contain this separator.
    static func storageAddress(_ address: String, chainId: String?) -> String {
        chainId.map { "\($0)|\(address)" } ?? address
    }

    var storedStash: String { Self.storageAddress(stash, chainId: chainId) }
    var storedController: String { Self.storageAddress(controller, chainId: chainId) }

    init(storedStash: String, storedController: String) throws {
        let stashParts = storedStash.split(separator: "|", maxSplits: 1).map(String.init)
        let controllerParts = storedController.split(separator: "|", maxSplits: 1).map(String.init)
        guard stashParts.count == controllerParts.count,
              stashParts.count == 1 || stashParts.first == controllerParts.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Inconsistent stash network"))
        }
        self.init(
            stash: stashParts.last ?? storedStash,
            controller: controllerParts.last ?? storedController,
            chainId: stashParts.count == 2 ? stashParts.first : nil
        )
    }
}

extension StashItem: Identifiable {
    var identifier: String { storedStash }
}
