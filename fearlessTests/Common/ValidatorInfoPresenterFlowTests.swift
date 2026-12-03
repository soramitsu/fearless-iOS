import Foundation
import XCTest
@testable import fearless

final class ValidatorInfoPresenterFlowTests: XCTestCase {
    func testSetupBindsListenerBeforeSynchronousLoadingCallback() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.setup()
        XCTAssertEqual(fixture.input.setups, 1)
        XCTAssertEqual(fixture.view.labels, ["loading"])
    }

    func testLoadedValidatorReplacesSpinnerWithMatchingAccountAndStake() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        XCTAssertEqual(fixture.view.labels, ["loading", "value"])
        guard case let .validatorInfo(model) = fixture.view.states.last else { return XCTFail("Missing details") }
        XCTAssertEqual(model.account.address, "reviewed-validator")
        let exposure = try fixture.data.exposure(model)
        XCTAssertEqual(exposure.totalStake.amount, "20.000 TST")
    }

    func testExplicitReloadReachesInteractorWithoutDiscardingDisplayedDetails() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.presenter.reload()
        XCTAssertEqual(fixture.input.reloads, 1)
        XCTAssertEqual(fixture.view.labels, ["loading", "value"])
    }

    func testLoadingFailureBecomesVisibleInsteadOfLeavingTheSpinner() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.setup()
        fixture.state.didReceiveError(NSError(domain: "validator-fetch", code: 19))
        XCTAssertEqual(fixture.view.labels, ["loading", "error"])
    }

    func testEmptyStateClearsPreviouslyDisplayedDetails() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.state.validatorInfo = nil
        fixture.presenter.modelStateDidChanged(viewModelState: fixture.state)
        XCTAssertEqual(fixture.view.labels.last, "empty")
    }

    func testEmptyStateCannotPresentPreviousValidatorsMinimumStake() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.presenter.presentMinStake()
        XCTAssertEqual(fixture.router.infos.count, 1)
        fixture.state.validatorInfo = nil
        fixture.presenter.modelStateDidChanged(viewModelState: fixture.state)
        fixture.presenter.presentMinStake()
        XCTAssertEqual(fixture.router.infos.count, 1)
    }

    func testAccountOptionsUseCurrentValidatorAndExactChain() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.presenter.presentAccountOptions()
        XCTAssertEqual(fixture.router.accounts.count, 1)
        XCTAssertEqual(fixture.router.accounts.first?.address, "reviewed-validator")
        XCTAssertEqual(fixture.router.accounts.first?.chain.chainId, fixture.asset.chain.chainId)
        XCTAssertEqual(fixture.router.accounts.first?.locale.languageCode, "en")
    }

    func testReplacedValidatorUsesNewAddressForAccountOptions() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.state.didReceiveValidatorInfo(SelectedValidatorInfo(address: "replacement", elected: false))
        fixture.presenter.presentAccountOptions()
        XCTAssertEqual(fixture.router.accounts.map(\.address), ["replacement"])
    }

    func testNoValidatorDoesNotOpenAccountOptions() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentAccountOptions()
        XCTAssertTrue(fixture.router.accounts.isEmpty)
    }

    func testMissingViewDoesNotOpenAccountOrIdentityDestinations() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.presenter.view = nil
        fixture.presenter.presentAccountOptions()
        fixture.presenter.presentIdentityItem(.link("https://example.invalid", tag: .web))
        fixture.presenter.activateEmail("validator@example.invalid")
        XCTAssertTrue(fixture.router.accounts.isEmpty)
        XCTAssertTrue(fixture.router.urls.isEmpty)
        XCTAssertTrue(fixture.router.emails.isEmpty)
    }

    func testTotalStakeUsesFreshAmountsRatherThanAnEarlierRenderedSnapshot() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.presenter.presentTotalStake()
        let first = try XCTUnwrap(fixture.router.amounts.first)
        XCTAssertEqual(
            first.map { $0.value(for: fixture.data.locale).balance.amount },
            ["4.000 TST", "16.000 TST", "20.000 TST"]
        )
        fixture.state.didReceiveValidatorInfo(SelectedValidatorInfo(address: "replacement", elected: false))
        fixture.presenter.presentTotalStake()
        XCTAssertEqual(fixture.router.amounts.count, 2)
        XCTAssertEqual(
            fixture.router.amounts[1].map { $0.value(for: fixture.data.locale).balance.amount },
            ["0.000 TST", "0.000 TST", "0.000 TST"]
        )
    }

    func testNoValidatorDoesNotOpenStakeAmounts() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentTotalStake()
        XCTAssertTrue(fixture.router.amounts.isEmpty)
    }

    func testMinimumStakeAlertUsesCurrentRewardThreshold() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load()
        fixture.presenter.presentMinStake()
        let text = try XCTUnwrap(fixture.router.infos.first ?? nil)
        XCTAssertTrue(text.contains("5 TST"), text)
    }

    func testUnelectedValidatorHasNoMinimumStakeAlert() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.load(SelectedValidatorInfo(address: "unelected", elected: false))
        fixture.presenter.presentMinStake()
        XCTAssertTrue(fixture.router.infos.isEmpty)
    }

    func testIdentityTextCannotTriggerExternalNavigation() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentIdentityItem(.text("https://example.invalid"))
        XCTAssertTrue(fixture.router.urls.isEmpty)
        XCTAssertTrue(fixture.router.emails.isEmpty)
    }

    func testWebIdentityKeepsExactUrlAndQuery() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentIdentityItem(.link("https://example.invalid/path?validator=one", tag: .web))
        XCTAssertEqual(fixture.router.urls.map(\.absoluteString), ["https://example.invalid/path?validator=one"])
    }

    func testMalformedWebIdentityCannotOpenABrowser() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentIdentityItem(.link("https://[", tag: .web))
        XCTAssertTrue(fixture.router.urls.isEmpty)
    }

    func testTwitterIdentityUsesExpectedProfilePath() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentIdentityItem(.link("reviewed_validator", tag: .twitter))
        XCTAssertEqual(fixture.router.urls.map(\.absoluteString), ["https://twitter.com/reviewed_validator"])
    }

    func testMatrixIdentityKeepsTheFullUserAndServer() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentIdentityItem(.link("@validator:example.invalid", tag: .riot))
        XCTAssertEqual(fixture.router.urls.map(\.absoluteString), ["https://matrix.to/#/@validator:example.invalid"])
    }

    func testEmailIdentityUsesOnlyTheRequestedRecipient() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.presentIdentityItem(.link("validator@example.invalid", tag: .email))
        let message = try XCTUnwrap(fixture.router.emails.first)
        XCTAssertEqual(message.recepients, ["validator@example.invalid"])
        XCTAssertEqual(message.subject, "")
        XCTAssertNil(message.body)
        XCTAssertTrue(fixture.router.alerts.isEmpty)
    }

    func testUnavailableEmailComposerReportsAnActionableError() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.router.canSendEmail = false
        fixture.presenter.presentIdentityItem(.link("validator@example.invalid", tag: .email))
        XCTAssertEqual(fixture.router.emails.count, 1)
        XCTAssertEqual(fixture.router.alerts.count, 1)
        XCTAssertFalse(fixture.router.alerts.first?.0?.isEmpty ?? true)
    }

    func testLocalizationDoesNotRenderBeforeViewSetup() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.state.validatorInfo = fixture.data.validator()
        fixture.view.isSetup = false
        fixture.presenter.applyLocalization()
        XCTAssertTrue(fixture.view.states.isEmpty)
        fixture.view.isSetup = true
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.labels, ["value"])
    }

    func testDetachedViewReceivesNoLateLoadingOrValue() throws {
        let fixture = try ValidatorInfoPresenterFixture()
        fixture.presenter.setup()
        fixture.presenter.view = nil
        fixture.state.didStartLoading()
        fixture.state.didReceiveValidatorInfo(fixture.data.validator())
        XCTAssertEqual(fixture.view.labels, ["loading"])
    }

    func testStateListenerDoesNotKeepDepartedPresenterAlive() throws {
        let state = ValidatorInfoRelaychainViewModelState()
        defer { state.setStateListener(nil) }
        weak var departed: ValidatorInfoPresenter?
        do {
            let fixture = try ValidatorInfoPresenterFixture()
            let presenter = try ValidatorInfoPresenter(
                interactor: fixture.input, wireframe: fixture.router, viewModelFactory: fixture.data.factory(.relay),
                viewModelState: state, chainAsset: fixture.asset, wallet: AccountGenerator.generateMetaAccount(),
                localizationManager: XCTUnwrap(fixture.presenter.localizationManager)
            )
            presenter.setup()
            departed = presenter
        }
        XCTAssertNil(departed)
    }
}
