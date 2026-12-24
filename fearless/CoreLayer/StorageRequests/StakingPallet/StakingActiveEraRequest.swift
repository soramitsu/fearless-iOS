import Foundation
import SSFModels
import SSFUtils

struct StakingActiveEraRequest: StorageRequest {
    var parametersType: StorageRequestParametersType {
        .simple
    }

    var storagePath: StorageCodingPath {
        .activeEra
    }
}
