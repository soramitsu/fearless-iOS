import Foundation
import XCTest
@testable import fearless

final class BondMoreSetupFactoryTests: XCTestCase {
    func testHintResourcesUseRequestedLocaleAndTheCorrectStakingFlow() throws {
        let f = BondMoreSetupFixture()
        for mode in BondMoreSetupFixture.Mode.allCases {
            let resource = try XCTUnwrap(f.factory(mode).buildHintViewModel(viewModelState: f.handle(mode).state, locale: Locale(identifier: "en")))
            for language in ["en", "de"] {
                let expected = R.string.localizable.stakingHintRewardBondMore(preferredLanguages: [language])
                XCTAssertEqual(resource.value(for: Locale(identifier: language)), expected)
            }
        }
    }

}
