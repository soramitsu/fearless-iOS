import Foundation
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

struct ValidatorInfoFactoryFixture {
    enum Mode: CaseIterable { case relay, pool }
    let locale = Locale(identifier: "en_US")
    let icon = ValidatorInfoIconProbe()
    let balance: BalanceViewModelFactory

    init() {
        let asset = ChainModelGenerator.generateAssetWithId("stake", symbol: "TST", assetPresicion: 2)
        balance = BalanceViewModelFactory(
            targetAssetInfo: asset.displayInfo,
            selectedMetaAccount: AccountGenerator.generateMetaAccount()
        )
    }

    func factory(_ mode: Mode) -> ValidatorInfoViewModelFactoryProtocol {
        switch mode {
        case .relay:
            return ValidatorInfoRelaychainViewModelFactory(iconGenerator: icon, balanceViewModelFactory: balance)
        case .pool:
            return ValidatorInfoPoolViewModelFactory(iconGenerator: icon, balanceViewModelFactory: balance)
        }
    }

    func state(_ mode: Mode, validator: SelectedValidatorInfo?) -> ValidatorInfoViewModelState {
        switch mode {
        case .relay:
            let state = ValidatorInfoRelaychainViewModelState()
            state.validatorInfo = validator
            return state
        case .pool:
            let state = ValidatorInfoPoolViewModelState()
            state.validatorInfo = validator
            return state
        }
    }

    func validator(
        identity: AccountIdentity? = nil, rewarded: Bool? = nil,
        limit: UInt32? = 2, slashed: Bool = false, elected: Bool = true
    ) -> SelectedValidatorInfo {
        SelectedValidatorInfo(
            address: "reviewed-validator", identity: identity,
            stakeInfo: ValidatorStakeInfo(
                nominators: [NominatorInfo(address: "one", stake: 9),
                             NominatorInfo(address: "two", stake: 2),
                             NominatorInfo(address: "three", stake: 5)],
                totalStake: 20, stakeReturn: Decimal(125) / 1000, maxNominatorsRewarded: limit
            ),
            myNomination: rewarded.map { .active(allocation: .init(amount: 5, isRewarded: $0)) },
            commission: Decimal(5) / 100, hasSlashes: slashed, elected: elected
        )
    }

    func model(_ mode: Mode, validator: SelectedValidatorInfo) throws -> ValidatorInfoViewModel {
        try XCTUnwrap(factory(mode).buildViewModel(
            viewModelState: state(mode, validator: validator), priceData: nil, locale: locale
        ))
    }

    func exposure(_ model: ValidatorInfoViewModel) throws -> ValidatorInfoViewModel.Exposure {
        guard case let .elected(exposure) = model.staking.status else {
            XCTFail("Expected elected validator exposure")
            throw URLError(.badServerResponse)
        }
        return exposure
    }

    func fullIdentity() throws -> AccountIdentity {
        let data = try JSONSerialization.data(withJSONObject: [
            "name": "child", "parentName": "parent", "parentAddress": "parent-address",
            "legal": "Reviewed Entity", "web": "https://example.invalid", "riot": "reviewed:example.invalid",
            "email": "reviewed@example.invalid", "twitter": "reviewed"
        ])
        return try JSONDecoder().decode(AccountIdentity.self, from: data)
    }

    func identityValues(_ model: ValidatorInfoViewModel) -> [String]? {
        model.identity?.map { item in
            switch item.value {
            case let .text(value): return "text:" + value
            case let .link(value, tag): return "\(tag):" + value
            }
        }
    }
}

final class ValidatorInfoIconProbe: IconGenerating {
    var addresses: [String] = []
    func generateFromAddress(_ address: String) throws -> DrawableIcon {
        addresses.append(address)
        throw URLError(.cannotDecodeContentData)
    }
}
