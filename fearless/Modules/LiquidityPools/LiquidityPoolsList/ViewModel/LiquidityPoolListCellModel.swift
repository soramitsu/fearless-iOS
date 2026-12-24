import Foundation
import SSFPools
import SSFPolkaswap

struct LiquidityPoolListCellModel {
    let tokenPairIconsVieWModel: TokenPairsIconViewModel
    let tokenPairNameLabelText: String?
    let rewardTokenNameLabelText: String?
    let apyLabelText: String?
    let stakingStatusLabelText: String?
    let reservesLabelText: String?
    let sortValue: Decimal
    let liquidityPair: LiquidityPair?
}

extension LiquidityPoolListCellModel {
    /// Finds "XOR / VAL" by "xor", "val", "xor val", "xor-val" and "xor/val".
    func matches(_ searchText: String) -> Bool {
        let name = tokenPairNameLabelText?.lowercased() ?? ""
        return searchText.lowercased().split { !$0.isLetter && !$0.isNumber }.allSatisfy { name.contains($0) }
    }
}
