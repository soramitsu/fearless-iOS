import Foundation
import RobinHood
import SSFUtils
import SSFModels

protocol EraStakersFetching {
    /// `completion` runs on the service's `syncQueue`, once, with the snapshot or why there is none.
    func fetchEraStakers(
        activeEra: UInt32,
        completion: @escaping ((Result<EraStakersInfo, Error>) -> Void)
    )
}
