import Foundation
import UIKit
import SSFModels

struct AssetManagementViewModel {
    var list: [AssetManagementTableSection]
    let filterButtonTitle: String
    let addAssetButtonIsHidden: Bool
    let dispayedChainAssets: [ChainAsset]
    var allChainAssets: [ChainAsset] = []
    var networkFilter: NetworkManagmentFilter?
    var search: String?
    var revision = UUID()
}

struct AssetManagementTableSection {
    let hasView: Bool
    let assetImage: ImageViewModelProtocol?
    let assetName: String?
    let assetCount: String?
    var isExpanded: Bool
    var cells: [AssetManagementTableCellViewModel]
    var isAllDisabled: Bool
    let totalBalance: Decimal
    let totalFiatBalance: Decimal
    let rank: UInt16
    var id: String = ""
}

struct AssetManagementTableCellViewModel {
    let chainAsset: ChainAsset
    let assetImage: ImageViewModelProtocol?
    let assetName: String
    let chainName: String
    var balance: BalanceViewModelProtocol
    var decimalPrice: Decimal
    var hidden: Bool
    var hasGroup: Bool
    var isLoadingBalance: Bool
    var preference: AssetPreference = .auto
    var preferenceCaption: String = ""
    var amount: Decimal = .zero
    var valueRole: PortfolioValueRole = .unpriced
}
