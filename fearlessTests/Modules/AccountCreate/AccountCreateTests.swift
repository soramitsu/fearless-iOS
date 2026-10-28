import XCTest
import UIKit
@testable import fearless
import SoraKeystore
import IrohaCrypto
import RobinHood
import Cuckoo
import SoraFoundation

class AccountCreateTests: XCTestCase {
    func testSuccessfullAccountCreation() {
        // given

        let view = MockAccountCreateViewProtocol()
        let wireframe = MockAccountCreateWireframeProtocol()

        let mnemonicCreator = IRMnemonicCreator()
        let interactor = AccountCreateInteractor(mnemonicCreator: mnemonicCreator)

        let usernameSetup = UsernameSetupModel(username: "myname")
        let presenter = AccountCreatePresenter(
            usernameSetup: usernameSetup,
            wireframe: wireframe,
            interactor: interactor,
            flow: .wallet
        )
        interactor.presenter = presenter
        presenter.view = view

        let setupExpectation = XCTestExpectation()

        stub(view) { stub in
            when(stub.didCompleteCryptoTypeSelection()).thenDoNothing()
            when(stub.didValidateSubstrateDerivationPath(any(FieldStatus.self))).thenDoNothing()
            when(stub.didValidateEthereumDerivationPath(any(FieldStatus.self))).thenDoNothing()
            when(stub.isSetup.get).thenReturn(false, true)
            when(stub.set(chainType: any(AccountCreateChainType.self))).thenDoNothing()
            when(stub.bind(substrateViewModel: any(InputViewModelProtocol.self))).thenDoNothing()
            when(stub.setEthereumCrypto(model: any(TitleWithSubtitleViewModel.self))).thenDoNothing()
            when(stub.bind(ethereumViewModel: any(InputViewModelProtocol.self))).thenDoNothing()

            when(stub.set(mnemonic: any([String].self))).then { _ in
                setupExpectation.fulfill()
            }

            when(stub.setSelectedSubstrateCrypto(model: any(SelectableViewModel<TitleWithSubtitleViewModel>.self)))
                .thenDoNothing()
        }

        let expectation = XCTestExpectation()

        var receivedRequest: MetaAccountImportMnemonicRequest?

        stub(wireframe) { stub in
            when(stub.confirm(from: any(AccountCreateViewProtocol?.self), flow: any(AccountConfirmFlow.self)))
                .then { _, flow in
                    if case let .wallet(request) = flow {
                        receivedRequest = request
                        expectation.fulfill()
                    }
                }
        }

        // when

        presenter.setup()

        wait(for: [setupExpectation], timeout: Constants.defaultExpectationDuration)

        presenter.proceed(withReplaced: nil)

        // then

        wait(for: [expectation], timeout: Constants.defaultExpectationDuration)

        XCTAssertEqual(receivedRequest?.username, usernameSetup.username)
    }

    func testSetupGeneratesTwentyFourWordMnemonic() {
        let presenter = MockAccountCreateInteractorOutputProtocol()
        let interactor = AccountCreateInteractor(mnemonicCreator: IRMnemonicCreator())
        interactor.presenter = presenter

        let expectation = XCTestExpectation()

        stub(presenter) { stub in
            when(stub.didReceive(mnemonic: any([String].self))).then { mnemonic in
                XCTAssertEqual(mnemonic.count, 24)
                expectation.fulfill()
            }
            when(stub.didReceiveMnemonicGeneration(error: any(Error.self))).thenDoNothing()
        }

        interactor.setup()

        wait(for: [expectation], timeout: Constants.defaultExpectationDuration)
    }
}

final class AccountCreateLayoutTests: XCTestCase {
    func testCurrentLocaleHasTitlesForWalletAndBackupFlows() {
        for flow: AccountCreateFlow in [.wallet, .backup] {
            let view = AccountCreateViewLayout(flow: flow)
            view.locale = Locale.current
            XCTAssertFalse(view.nextButton.imageWithTitleView?.title?.isEmpty ?? true)
            if case .wallet = flow {
                XCTAssertFalse(view.backupButton.imageWithTitleView?.title?.isEmpty ?? true)
            }
        }
    }

    func testFlowControlsIncludeBackupOnlyForWalletCreation() {
        let chain = ChainModelGenerator.generate(count: 1)[0]
        let model = UniqueChainModel(meta: AccountGenerator.generateMetaAccount(), chain: chain)
        let wallet = AccountCreateViewLayout(flow: .wallet)
        let singleChain = AccountCreateViewLayout(flow: .chain(model: model))
        let backup = AccountCreateViewLayout(flow: .backup)
        XCTAssertEqual(wallet.buttonVStackView.arrangedSubviews.count, 2)
        XCTAssertTrue(wallet.buttonVStackView.arrangedSubviews.contains(wallet.backupButton))
        XCTAssertEqual(singleChain.buttonVStackView.arrangedSubviews.count, 1)
        XCTAssertTrue(singleChain.backupButton.isHidden)
        XCTAssertEqual(backup.buttonVStackView.arrangedSubviews.count, 1)
        XCTAssertNotNil(wallet.ethereumDerivationPathField.inputAccessoryView as? UIToolbar)
    }

    func testChainTypeSwitchingUpdatesEveryRelatedDerivationControl() {
        let view = AccountCreateViewLayout(flow: .wallet)
        let cases: [(AccountCreateChainType, (Bool, Bool))] = [
            (.both, (true, true)), (.substrate, (true, false)), (.ethereum, (false, true)), (.universal, (false, false))
        ]
        for (type, visibility) in cases {
            view.set(chainType: type)
            for control: UIView in [view.substrateDerivationPathField, view.substrateDerivationPathImage,
                                    view.substrateDerivationPathLabel, view.substrateCryptoTypeView] {
                XCTAssertEqual(control.isHidden, !visibility.0)
            }
            for control: UIView in [view.ethereumDerivationPathField, view.ethereumDerivationPathImage,
                                    view.ethereumDerivationPathLabel, view.ethereumCryptoTypeView] {
                XCTAssertEqual(control.isHidden, !visibility.1)
            }
        }
    }

    func testChangingLocaleRefreshesFlowSpecificButtonText() {
        let wallet = AccountCreateViewLayout(flow: .wallet)
        let backup = AccountCreateViewLayout(flow: .backup)
        for locale in [Locale(identifier: "ja"), Locale(identifier: "en")] {
            wallet.locale = locale
            backup.locale = locale
            XCTAssertEqual(
                wallet.nextButton.imageWithTitleView?.title,
                R.string.localizable.accountConfirmationTitle(preferredLanguages: locale.rLanguages)
            )
            XCTAssertEqual(
                backup.nextButton.imageWithTitleView?.title,
                R.string.localizable.commonContinue(preferredLanguages: locale.rLanguages)
            )
        }
    }

    func testZKeyboardMovementUpdatesExistingButtonContainerConstraint() {
        let view = AccountCreateViewLayout(flow: .wallet)
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        view.layoutIfNeeded()
        XCTAssertNotNil(view.keyboardAdoptableConstraint)
        let initialBottom = view.buttonVStackView.frame.maxY
        view.handleKeyboard(frame: CGRect(x: 0, y: 544, width: 390, height: 300))
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(view.buttonVStackView.frame.maxY, initialBottom - 300, accuracy: 1)
        view.handleKeyboard(frame: .zero)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        XCTAssertEqual(view.buttonVStackView.frame.maxY, initialBottom, accuracy: 1)
    }
}
