import Foundation
import XCTest
@testable import fearless

@MainActor
final class PoolManageRefreshContractTests: XCTestCase {
    func testLanguageChangeRefreshesAnAlreadyRenderedStakeTotal() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(stakeInfo: try fixture.member())
        let previous = fixture.root.totalStakeLabel.attributedText?.string
        let initiallyJapanese = try PoolManageScreenFixture()
        initiallyJapanese.locale.selectedLocalization = "ja"
        initiallyJapanese.presenter.didReceive(stakeInfo: try initiallyJapanese.member())
        let expected = try XCTUnwrap(initiallyJapanese.root.totalStakeLabel.attributedText?.string)
        XCTAssertNotEqual(previous, expected)
        fixture.locale.selectedLocalization = "ja"
        XCTAssertEqual(fixture.root.totalStakeLabel.attributedText?.string, expected)
    }

    func testLocaleChangeRefreshesAnAlreadyRenderedBalanceWithoutAnotherAccountEvent() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1234)))
        let previous = fixture.root.balanceView.valueTop.text
        let initiallyRussian = try PoolManageScreenFixture()
        initiallyRussian.locale.selectedLocalization = "ru"
        initiallyRussian.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1234)))
        let expected = try XCTUnwrap(initiallyRussian.root.balanceView.valueTop.text)
        XCTAssertNotEqual(previous, expected)
        fixture.locale.selectedLocalization = "ru"
        XCTAssertEqual(fixture.root.balanceView.valueTop.text, expected)
    }

    func testFailureChannelsLogWithoutErasingTheLastKnownClaimOrRouting() throws {
        let fixture = try PoolManageScreenFixture()
        fixture.presenter.didReceive(pendingRewards: 56)
        let amount = fixture.root.claimView.subtitle
        let failure = NSError(domain: "pool-management-refresh", code: 21)
        fixture.presenter.didReceive(error: failure)
        fixture.presenter.didReceive(palletIdResult: .failure(failure))
        fixture.presenter.didReceive(existentialDepositResult: .failure(failure))
        fixture.presenter.didReceiveValidators(result: .failure(failure))
        fixture.presenter.didReceive(pendingRewardsError: failure)
        XCTAssertEqual(fixture.logger.errors.count, 5)
        XCTAssertTrue(fixture.logger.errors.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(fixture.root.claimView.subtitle, amount)
        XCTAssertFalse(fixture.root.claimView.isHidden)
        XCTAssertTrue(fixture.router.routes.isEmpty)
        XCTAssertTrue(fixture.interactor.balanceAccounts.isEmpty)
    }
}
