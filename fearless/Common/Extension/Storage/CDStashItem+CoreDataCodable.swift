import Foundation
import CoreData
import RobinHood
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage

    extension SSFAssetManagmentStorage.CDStashItem: CoreDataCodable {
        public func populate(from decoder: Decoder, using _: NSManagedObjectContext) throws {
            let stashItem = try StashItem(from: decoder)

            stash = stashItem.storedStash
            controller = stashItem.storedController
        }

        public func encode(to encoder: Encoder) throws {
            guard let stash = stash, let controller = controller else {
                return
            }

            try StashItem(storedStash: stash, storedController: controller).encode(to: encoder)
        }
    }
#endif
