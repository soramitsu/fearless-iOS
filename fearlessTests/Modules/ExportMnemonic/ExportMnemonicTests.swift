import XCTest
@testable import fearless
import SoraKeystore
import SoraFoundation
import RobinHood
import Cuckoo
import IrohaCrypto
import UIKit

class ExportMnemonicTests: XCTestCase {
    func testMnemonicCreationProvisionsBitcoinMainnetAccount() throws {
        let mnemonic = try IRMnemonicCreator().mnemonic(
            fromList: "legal winner thank year wave sausage worth useful legal winner thank yellow"
        )
        let request = MetaAccountImportMnemonicRequest(
            mnemonic: mnemonic,
            username: "Bitcoin wallet",
            substrateDerivationPath: "",
            ethereumDerivationPath: DerivationPathConstants.defaultEthereum,
            cryptoType: .sr25519,
            defaultChainId: nil
        )
        let operation = MetaAccountOperationFactory(keystore: InMemoryKeychain())
            .newMetaAccountOperation(request: request, isBackuped: true)

        OperationQueue().addOperations([operation], waitUntilFinished: true)
        let wallet = try operation.extractResultData(
            throwing: BaseOperationError.parentOperationCancelled
        )
        let account = try XCTUnwrap(wallet.fetch(
            for: UniversalWalletRegistry.bitcoinMainnetChainModel.accountRequest()
        ))

        XCTAssertTrue(account.isChainAccount)
        XCTAssertEqual(account.chainId, UniversalWalletRegistry.bitcoinMainnet.chainId)
        XCTAssertEqual(account.cryptoType, .ecdsa)
        XCTAssertTrue(account.toAddress()?.hasPrefix("bc1") == true)
    }

    func testSubstrateExport() throws {
        // given

        let keychain = InMemoryKeychain()

        let storageFacade = UserDataStorageTestFacade()
        let repository = AccountRepositoryFactory.createRepository(for: storageFacade)

        let derivationPath = "//some//work"
        let request = MetaAccountImportMnemonicRequest(
            mnemonic: try IRMnemonicCreator().randomMnemonic(.entropy128),
            username: "fearless",
            substrateDerivationPath: derivationPath,
            ethereumDerivationPath: DerivationPathConstants.defaultEthereum,
            cryptoType: .sr25519,
            defaultChainId: nil
        )
        let createOperation = MetaAccountOperationFactory(keystore: keychain)
            .newMetaAccountOperation(request: request, isBackuped: true)
        OperationQueue().addOperations([createOperation], waitUntilFinished: true)
        let givenAccount = try createOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)

        // when

        let view = MockExportGenericViewProtocol()

        let setupExpectation = XCTestExpectation()

        stub(view) { stub in
            when(stub.controller.get).thenReturn(UIViewController())

            when(stub.set(viewModel: any(MultipleExportGenericViewModelProtocol.self))).then { _ in
                setupExpectation.fulfill()
            }
        }

        let wireframe = MockExportMnemonicWireframeProtocol()

        let confirmationExpectation = XCTestExpectation()

        stub(wireframe) { stub in
            when(stub.present(viewModel: any(SheetAlertPresentableViewModel.self), from: any(ControllerBackedProtocol?.self))).then { viewModel in
                viewModel.0.actions.first?.handler?()
            }

            when(stub.openConfirmationForMnemonic(any(IRMnemonicProtocol.self), wallet: any(fearless.MetaAccountModel.self), from: any(ExportGenericViewProtocol?.self))).then { _ in
                confirmationExpectation.fulfill()
            }
        }
        
        let chain = ChainModelGenerator.generateChain(
            generatingAssets: 1,
            addressPrefix: UInt16(fearless.SNAddressType.genericSubstrate.rawValue)
        )
        let accountResponse = fearless.ChainAccountResponse(
            chainId: chain.chainId,
            accountId: try XCTUnwrap(givenAccount.substrateAccountId),
            publicKey: try XCTUnwrap(givenAccount.substratePublicKey),
            name: givenAccount.name,
            cryptoType: CryptoType(rawValue: givenAccount.substrateCryptoType) ?? .sr25519,
            addressPrefix: chain.addressPrefix,
            isEthereumBased: false,
            isChainAccount: false,
            walletId: givenAccount.metaId
        )

        let presenter = ExportMnemonicPresenter(flow: .multiple(wallet: givenAccount,
                                                                accounts: [ChainAccountInfo(chain: chain, account: accountResponse)]),
                                                localizationManager: LocalizationManager.shared)

        let interactor = ExportMnemonicInteractor(keystore: keychain,
                                                  repository: AnyDataProviderRepository(repository),
                                                  operationManager: OperationManagerFacade.sharedManager)

        presenter.view = view
        presenter.wireframe = wireframe
        presenter.interactor = interactor

        interactor.presenter = presenter

        presenter.setup()

        // then

        wait(for: [setupExpectation], timeout: Constants.defaultExpectationDuration)

        // when

        presenter.activateExport()

        // then

        wait(for: [confirmationExpectation], timeout: Constants.defaultExpectationDuration)
        
        guard let mnemonic = presenter.exportDatas?.first?.mnemonic,
              let substrateDerivationPath = presenter.exportDatas?.first?.derivationPath,
              let cryptoType = presenter.exportDatas?.first?.cryptoType else {
                  XCTFail()
                  return
              }
        let importRequest = MetaAccountImportMnemonicRequest(
            mnemonic: mnemonic,
            username: "testUsername",
            substrateDerivationPath: substrateDerivationPath,
            ethereumDerivationPath: DerivationPathConstants.defaultEthereum,
            cryptoType: cryptoType,
            defaultChainId: nil
        )
        let operationFactory = MetaAccountOperationFactory(keystore: keychain)
        let importOperation = operationFactory.newMetaAccountOperation(request: importRequest, isBackuped: true)
        OperationQueue().addOperations([importOperation], waitUntilFinished: true)
        let importedAccount: MetaAccountModel = try importOperation
            .extractResultData(throwing: BaseOperationError.parentOperationCancelled)

        XCTAssertEqual(givenAccount.substrateCryptoType, importedAccount.substrateCryptoType)
        XCTAssertEqual(try XCTUnwrap(givenAccount.substrateAccountId), importedAccount.substrateAccountId)
        XCTAssertEqual(try XCTUnwrap(givenAccount.substratePublicKey), importedAccount.substratePublicKey)
    }
    
    func testEthereumExport() throws {
        // given

        let keychain = InMemoryKeychain()

        let storageFacade = UserDataStorageTestFacade()
        let repository = AccountRepositoryFactory.createRepository(for: storageFacade)

        let derivationPath = DerivationPathConstants.testEthereum
        let request = MetaAccountImportMnemonicRequest(
            mnemonic: try IRMnemonicCreator().randomMnemonic(.entropy128),
            username: "fearless",
            substrateDerivationPath: "",
            ethereumDerivationPath: derivationPath,
            cryptoType: .sr25519,
            defaultChainId: nil
        )
        let createOperation = MetaAccountOperationFactory(keystore: keychain)
            .newMetaAccountOperation(request: request, isBackuped: true)
        OperationQueue().addOperations([createOperation], waitUntilFinished: true)
        let givenAccount = try createOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)

        // when

        let view = MockExportGenericViewProtocol()

        let setupExpectation = XCTestExpectation()

        stub(view) { stub in
            when(stub.controller.get).thenReturn(UIViewController())

            when(stub.set(viewModel: any(MultipleExportGenericViewModelProtocol.self))).then { _ in
                setupExpectation.fulfill()
            }
        }

        let wireframe = MockExportMnemonicWireframeProtocol()

        let confirmationExpectation = XCTestExpectation()

        stub(wireframe) { stub in
            when(stub.present(viewModel: any(SheetAlertPresentableViewModel.self), from: any(ControllerBackedProtocol?.self))).then { param in
                param.0.actions.first?.handler?()
            }

            when(stub.openConfirmationForMnemonic(any(IRMnemonicProtocol.self), wallet: any(fearless.MetaAccountModel.self), from: any(ExportGenericViewProtocol?.self))).then { _ in
                confirmationExpectation.fulfill()
            }
        }
        
        let chain = ChainModelGenerator.generateChain(generatingAssets: 1, addressPrefix: 0)
        let ethereumPublicKey = try XCTUnwrap(givenAccount.ethereumPublicKey)
        let ethereumAddress = try XCTUnwrap(givenAccount.ethereumAddress)
        let accountResponse = fearless.ChainAccountResponse(
            chainId: chain.chainId,
            accountId: ethereumAddress,
            publicKey: ethereumPublicKey,
            name: givenAccount.name,
            cryptoType: .ecdsa,
            addressPrefix: chain.addressPrefix,
            isEthereumBased: true,
            isChainAccount: false,
            walletId: givenAccount.metaId
        )

        let presenter = ExportMnemonicPresenter(flow: .multiple(wallet: givenAccount,
                                                                accounts: [ChainAccountInfo(chain: chain, account: accountResponse)]),
                                                localizationManager: LocalizationManager.shared)

        let interactor = ExportMnemonicInteractor(keystore: keychain,
                                                  repository: AnyDataProviderRepository(repository),
                                                  operationManager: OperationManagerFacade.sharedManager)

        presenter.view = view
        presenter.wireframe = wireframe
        presenter.interactor = interactor

        interactor.presenter = presenter

        presenter.setup()

        // then

        wait(for: [setupExpectation], timeout: Constants.defaultExpectationDuration)

        // when

        presenter.activateExport()

        // then

        wait(for: [confirmationExpectation], timeout: Constants.defaultExpectationDuration)
        
        guard let mnemonic = presenter.exportDatas?.first?.mnemonic else {
                  XCTFail()
                  return
              }
        let importRequest = MetaAccountImportMnemonicRequest(
            mnemonic: mnemonic,
            username: "testUsername",
            substrateDerivationPath: "",
            ethereumDerivationPath: presenter.exportDatas?.first?.derivationPath ?? DerivationPathConstants.defaultEthereum,
            cryptoType: .sr25519,
            defaultChainId: nil
        )
        let operationFactory = MetaAccountOperationFactory(keystore: keychain)
        let importOperation = operationFactory.newMetaAccountOperation(request: importRequest, isBackuped: true)
        OperationQueue().addOperations([importOperation], waitUntilFinished: true)
        let importedAccount: MetaAccountModel = try importOperation
            .extractResultData(throwing: BaseOperationError.parentOperationCancelled)

        XCTAssertEqual(givenAccount.substrateCryptoType, importedAccount.substrateCryptoType)
        XCTAssertEqual(try XCTUnwrap(givenAccount.substrateAccountId), importedAccount.substrateAccountId)
        XCTAssertEqual(try XCTUnwrap(givenAccount.substratePublicKey), importedAccount.substratePublicKey)
    }
}

@MainActor
final class ExportGenericPresentationTests: XCTestCase {
    private let languages = ["en", "ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi"]
    private let categories: [UIContentSizeCategory] = [.large, .accessibilityExtraExtraExtraLarge]
    private nonisolated static let words = (1 ... 12).map {
        $0 == 12 ? "publicwordwithanintentionallylongunbrokenpresentationfixture" : "publicword\($0)"
    }

    private nonisolated static let publicData = "PUBLIC-DISPLAY-FIXTURE-" +
        String(repeating: "0123456789abcdef", count: 8)

    private final class Presenter: ExportGenericPresenterProtocol {
        weak var view: ExportGenericViewProtocol?
        let flow: ExportFlow
        let model: MultiExportViewModel
        var setups = 0
        var appearances = 0
        var main = 0
        var accessory = 0
        var substrate = 0
        var ethereum = 0

        init(option: ExportOption, single: Bool = false) {
            let wallet = AccountGenerator.generateMetaAccount()
            flow = single
                ? .single(
                    chain: ChainModelGenerator.generateChain(generatingAssets: 0, addressPrefix: 0),
                    address: "public-presentation-fixture",
                    wallet: wallet
                )
                : .multiple(wallet: wallet, accounts: [])
            let models: [ExportGenericViewModelProtocol] = [false, true].map { ethereum in
                if option == .mnemonic {
                    return ExportMnemonicViewModel(
                        option: option,
                        chain: nil,
                        cryptoType: ethereum ? .ecdsa : .sr25519,
                        derivationPath: ethereum ? "public-ethereum-path" : "public-substrate-path",
                        mnemonic: ExportGenericPresentationTests.words,
                        ethereumBased: ethereum
                    )
                }
                return ExportStringViewModel(
                    option: option,
                    chain: nil,
                    cryptoType: ethereum ? .ecdsa : .sr25519,
                    derivationPath: "public-display-path",
                    data: ExportGenericPresentationTests.publicData,
                    ethereumBased: ethereum
                )
            }
            model = MultiExportViewModel(viewModels: models, option: option, flow: flow)
        }

        func setup() { setups += 1; view?.set(viewModel: model) }
        func didLoadView() { appearances += 1 }
        func activateExport() { main += 1 }
        func activateAccessoryOption() { accessory += 1 }
        func didTapExportSubstrateButton() { substrate += 1 }
        func didTapExportEthereumButton() { ethereum += 1 }
    }

    func testExportGenericAllLocalesAndTextSizes() async throws {
        for language in languages {
            for category in categories {
                for (
                    option,
                    optionName
                ) in [(ExportOption.mnemonic, "mnemonic"), (.seed, "seed"), (.keystore, "json")] {
                        let localization = try XCTUnwrap(LocalizationManager(localization: language))
                        let (controller, presenter) = makeController(option: option, localization: localization)
                        let window = try show(controller, category: category)
                        defer { close(window) }
                        await settle(window)
                        let name = "\(optionName)-\(language)-\(category.rawValue)"
                        capture(window, name: name + "-top")
                        XCTAssertEqual(presenter.setups, 1)
                        let details = descendants(controller.view).compactMap { $0 as? DetailsTriangularedView }
                        let source = try XCTUnwrap(details.first)
                        if FWAppearance.exportGenericRestyled {
                            XCTAssertEqual(
                                source.subtitleLabel?.font.pointSize,
                                UIFont.fw(
                                    .bodyL,
                                    locale: localization.selectedLocale,
                                    compatibleWith: controller.traitCollection
                                ).pointSize
                            )
                            assertDetailsFit(source)
                        }
                        if option == .mnemonic {
                            let mnemonic = try XCTUnwrap(
                                descendants(controller.view)
                                    .compactMap { $0 as? TitledMnemonicView }.first
                            )
                            XCTAssertEqual(
                                descendants(controller.view).compactMap { $0 as? TitledMnemonicView }.count,
                                1
                            )
                            let words = wordLabels(mnemonic)
                            XCTAssertEqual(words.count, Self.words.count)
                            XCTAssertEqual(Set(words.compactMap(\.text)), Set(Self.words))
                            if FWAppearance.exportGenericRestyled {
                                XCTAssertEqual(
                                    mnemonic.contentView.wordFontInColumn.pointSize,
                                    UIFont.fw(
                                        .phraseWord,
                                        locale: localization.selectedLocale,
                                        compatibleWith: controller.traitCollection
                                    ).pointSize
                                )
                                assertMnemonicFit(mnemonic)
                            }
                            await reveal(try XCTUnwrap(words.last), in: window)
                            capture(window, name: name + "-last-word")
                        } else if option == .seed {
                            let values = descendants(controller.view).compactMap { $0 as? MultilineTriangularedView }
                            XCTAssertEqual(values.count, 2)
                            for value in values {
                                XCTAssertEqual(value.subtitleLabel.text, Self.publicData)
                                if FWAppearance.exportGenericRestyled {
                                    assertLabelsFit(value)
                                    XCTAssertLessThanOrEqual(
                                        value.titleLabel.frame.maxY,
                                        value.subtitleLabel.frame.minY
                                    )
                                    if category.isAccessibilityCategory {
                                        XCTAssertGreaterThan(value.subtitleLabel.font.pointSize, 20)
                                    }
                                }
                            }
                            await reveal(try XCTUnwrap(values.last), in: window)
                            capture(window, name: name + "-last-value")
                        } else if FWAppearance.exportGenericRestyled {
                            for value in details.dropFirst() {
                                XCTAssertEqual(value.subtitle, Self.publicData)
                                XCTAssertEqual(value.subtitleLabel?.numberOfLines, 1)
                                XCTAssertEqual(value.subtitleLabel?.lineBreakMode, .byTruncatingMiddle)
                                assertDetailsFit(value)
                            }
                        }
                        for (index, action) in actionButtons(controller).enumerated() {
                            await reveal(action, in: window)
                            capture(window, name: name + "-action-\(index)")
                            if FWAppearance.exportGenericRestyled { assertLabelsFit(action) }
                            assertHit(action, in: window)
                        }
                    }
            }
        }
    }

    func testExportGenericCallbacksAndLocalizedRebinding() async throws {
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let (controller, presenter) = makeController(option: .keystore, localization: localization)
        let window = try show(controller, category: .accessibilityExtraExtraExtraLarge)
        defer { close(window) }
        await settle(window)
        for language in ["en", "ru", "ja"] {
            localization.selectedLocalization = language
            controller.applyLocalization()
            await settle(window)
            let actions = actionButtons(controller)
            XCTAssertEqual(actions.count, 3)
            for action in actions { await activate(action, in: window) }
            capture(window, name: "json-callbacks-\(language)")
        }
        XCTAssertEqual(presenter.setups, 1)
        XCTAssertEqual(presenter.substrate, 3)
        XCTAssertEqual(presenter.ethereum, 3)
        XCTAssertEqual(presenter.accessory, 3)
        XCTAssertEqual(presenter.main, 0)
    }

    func testExportGenericLiveLocaleTypeWidthAndAdvanced() async throws {
        try XCTSkipUnless(FWAppearance.exportGenericRestyled)
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let (controller, presenter) = makeController(option: .mnemonic, localization: localization, single: true)
        let window = try show(controller, category: .large)
        defer { close(window) }
        await settle(window)
        let expansion = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? ExpandableActionControl }.first)
        await reveal(expansion, in: window)
        assertHit(expansion, in: window)
        expansion.sendActions(for: .touchUpInside)
        await settle(window)
        localization.selectedLocalization = "ja"
        controller.applyLocalization()
        if #available(iOS 17.0, *) {
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        }
        await settle(window)
        let locale = localization.selectedLocale
        let mnemonic = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? TitledMnemonicView }.first)
        XCTAssertEqual(
            mnemonic.contentView.wordFontInColumn.pointSize,
            UIFont.fw(.phraseWord, locale: locale, compatibleWith: controller.traitCollection).pointSize
        )
        let network = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? DetailsTriangularedView }.first)
        XCTAssertEqual(network.title, R.string.localizable.commonNetwork(preferredLanguages: locale.rLanguages))
        XCTAssertTrue(expansion.isActivated)
        for width in [CGFloat(640), 320] {
            window.frame.size.width = width
            await settle(window)
            assertMnemonicFit(mnemonic)
            await reveal(try XCTUnwrap(wordLabels(mnemonic).last), in: window)
            capture(window, name: "live-ja-AX5-width-\(Int(width))")
        }
        XCTAssertEqual(Set(wordLabels(mnemonic).compactMap(\.text)), Set(Self.words))
        let details = descendants(controller.view).compactMap { $0 as? DetailsTriangularedView }
        for (index, detail) in details.enumerated() {
            assertDetailsFit(detail)
            await reveal(detail, in: window)
            capture(window, name: "live-ja-AX5-detail-\(index)")
        }
        await activate(expansion, in: window)
        XCTAssertFalse(expansion.isActivated)
        await activate(expansion, in: window)
        XCTAssertTrue(expansion.isActivated)
        assertMnemonicFit(mnemonic)
        let action = try XCTUnwrap(actionButtons(controller).first)
        await activate(action, in: window)
        XCTAssertEqual(presenter.main, 1)
        XCTAssertEqual(presenter.setups, 1)
        capture(window, name: "live-ja-AX5-action")
    }

    func testExportGenericLiveBoldTextAndRepeatedRefresh() async throws {
        try XCTSkipUnless(FWAppearance.exportGenericRestyled)
        for option in [ExportOption.mnemonic, .seed, .keystore] {
            let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
            let (controller, presenter) = makeController(option: option, localization: localization)
            let window = try show(controller, category: .accessibilityExtraExtraExtraLarge)
            defer { close(window) }
            if #available(iOS 17.0, *) { window.traitOverrides.legibilityWeight = .regular }
            await settle(window)
            let source = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? DetailsTriangularedView }.first)
            let regular = try XCTUnwrap(source.subtitleLabel?.font)
            let count = actionButtons(controller).count
            if #available(iOS 17.0, *) { window.traitOverrides.legibilityWeight = .bold }
            await settle(window)
            let bold = try XCTUnwrap(source.subtitleLabel?.font)
            XCTAssertGreaterThan(fontWeight(bold), fontWeight(regular))
            XCTAssertEqual(bold.pointSize, regular.pointSize)
            assertDetailsFit(source)
            if let mnemonic = descendants(controller.view).compactMap({ $0 as? TitledMnemonicView }).first {
                assertMnemonicFit(mnemonic)
            }
            await reveal(source, in: window)
            capture(window, name: "bold-\(option)")
            if #available(iOS 17.0, *) { window.traitOverrides.legibilityWeight = .regular }
            await settle(window)
            XCTAssertEqual(source.subtitleLabel?.font.fontName, regular.fontName)
            XCTAssertEqual(source.subtitleLabel?.font.pointSize, regular.pointSize)
            for _ in 0 ..< 3 { controller.applyLocalization(); await settle(window) }
            XCTAssertEqual(actionButtons(controller).count, count)
            XCTAssertEqual(presenter.setups, 1)
            for action in actionButtons(controller) { await reveal(action, in: window); assertHit(action, in: window) }
        }
    }

    func testExportGenericRebindingWordCountsAndBoundedJSONPreview() async throws {
        try XCTSkipUnless(FWAppearance.exportGenericRestyled)
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let (controller, presenter) = makeController(option: .mnemonic, localization: localization)
        let window = try show(controller, category: .accessibilityExtraExtraExtraLarge)
        defer { close(window) }
        await settle(window)
        for count in [24, 12] {
            let words = (1 ... count).map { "publicword\($0)" }
            let model = ExportMnemonicViewModel(
                option: .mnemonic,
                chain: nil,
                cryptoType: .sr25519,
                derivationPath: "public-path",
                mnemonic: words,
                ethereumBased: false
            )
            controller
                .set(viewModel: MultiExportViewModel(
                    viewModels: [model, model],
                    option: .mnemonic,
                    flow: presenter.flow
                ))
            await settle(window)
            let views = descendants(controller.view).compactMap { $0 as? TitledMnemonicView }
            XCTAssertEqual(views.count, 1)
            let mnemonic = try XCTUnwrap(views.first)
            XCTAssertEqual(wordLabels(mnemonic).count, count)
            XCTAssertEqual(Set(wordLabels(mnemonic).compactMap(\.text)), Set(words))
            assertMnemonicFit(mnemonic)
            await reveal(try XCTUnwrap(wordLabels(mnemonic).last), in: window)
            capture(window, name: "rebind-\(count)-words")
        }
        close(window)
        let (jsonController, jsonPresenter) = makeController(option: .keystore, localization: localization)
        let jsonWindow = try show(jsonController, category: .accessibilityExtraExtraExtraLarge)
        defer { close(jsonWindow) }
        await settle(jsonWindow)
        let data = String(repeating: Self.publicData, count: 40)
        let models = [false, true].map { ethereum in
            ExportStringViewModel(
                option: .keystore,
                chain: nil,
                cryptoType: .sr25519,
                derivationPath: nil,
                data: data,
                ethereumBased: ethereum
            )
        }
        jsonController
            .set(viewModel: MultiExportViewModel(viewModels: models, option: .keystore, flow: jsonPresenter.flow))
        await settle(jsonWindow)
        XCTAssertEqual(actionButtons(jsonController).count, 3)
        let value = try XCTUnwrap(descendants(jsonController.view).compactMap { $0 as? DetailsTriangularedView }.last)
        XCTAssertEqual(value.subtitle, data)
        XCTAssertEqual(value.subtitleLabel?.numberOfLines, 1)
        XCTAssertEqual(value.subtitleLabel?.lineBreakMode, .byTruncatingMiddle)
        XCTAssertLessThan(value.bounds.height, 500)
        assertDetailsFit(value)
        await reveal(value, in: jsonWindow)
        capture(jsonWindow, name: "large-public-JSON-bounded-preview")
    }

    private func fontWeight(_ font: UIFont) -> CGFloat {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        return (traits?[.weight] as? NSNumber).map { CGFloat(truncating: $0) } ?? 0
    }

    private func assertDetailsFit(_ view: DetailsTriangularedView, file: StaticString = #filePath, line: UInt = #line) {
        assertLabelsFit(view, file: file, line: line)
        if let subtitle = view.subtitleLabel {
            XCTAssertLessThanOrEqual(view.titleLabel.frame.maxY, subtitle.frame.minY, file: file, line: line)
            XCTAssertLessThanOrEqual(subtitle.frame.maxY, view.bounds.height + 0.5, file: file, line: line)
        }
    }

    private func assertMnemonicFit(_ view: TitledMnemonicView, file: StaticString = #filePath, line: UInt = #line) {
        for word in wordLabels(view) {
            assertHorizontallyContained(word, in: view, file: file, line: line)
            let frame = word.convert(word.bounds, to: view)
            XCTAssertGreaterThanOrEqual(frame.minY, view.titleLabel.frame.maxY, file: file, line: line)
            XCTAssertLessThanOrEqual(frame.maxY, view.bounds.height + 0.5, file: file, line: line)
        }
    }

    private func makeController(option: ExportOption, localization: LocalizationManager, single: Bool = false)
        -> (ExportGenericViewController, Presenter) {
        let main: LocalizableResource<String>? = option == .seed ? nil : LocalizableResource { locale in
            option == .mnemonic ? R.string.localizable.commonContinue(preferredLanguages: locale.rLanguages)
                : R.string.localizable.accountExportAction(preferredLanguages: locale.rLanguages)
        }
        let accessory: LocalizableResource<String>? = option == .keystore ? LocalizableResource { locale in
            R.string.localizable.commonChangePassword(preferredLanguages: locale.rLanguages)
        } : nil
        let factory = UIFactory()
        let controller = ExportGenericViewController(
            uiFactory: factory,
            binder: ExportGenericViewModelBinder(uiFactory: factory),
            mainTitle: main,
            accessoryTitle: accessory
        )
        let presenter = Presenter(option: option, single: single)
        presenter.view = controller
        controller.presenter = presenter
        controller.localizationManager = localization
        return (controller, presenter)
    }

    private func wordLabels(_ view: UIView) -> [UILabel] {
        descendants(view).compactMap { $0 as? UILabel }.filter { $0.text?.hasPrefix("publicword") == true }
    }

    private func actionButtons(_ controller: UIViewController) -> [TriangularedButton] {
        descendants(controller.view).compactMap { $0 as? TriangularedButton }
            .filter { isVisible($0) }
            .sorted {
                $0.convert($0.bounds, to: controller.view).minY < $1.convert($1.bounds, to: controller.view).minY
            }
    }

    private func assertLabelsFit(_ view: UIView, file: StaticString = #filePath, line: UInt = #line) {
        for label in descendants(view).compactMap({ $0 as? UILabel }).filter({ isVisible($0) }) {
            let fit = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fit.height, label.bounds.height + 0.5, file: file, line: line)
            assertHorizontallyContained(label, in: view, file: file, line: line)
        }
    }

    private func assertHorizontallyContained(
        _ child: UIView,
        in parent: UIView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let frame = child.convert(child.bounds, to: parent)
        XCTAssertGreaterThanOrEqual(frame.minX, -0.5, file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, parent.bounds.width + 0.5, file: file, line: line)
    }

    private func assertHit(
        _ control: UIControl,
        in window: UIWindow,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let frame = control.convert(control.bounds, to: window)
        XCTAssertGreaterThanOrEqual(control.bounds.height, 44, file: file, line: line)
        let hit = window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil)
        XCTAssertTrue(hit === control || hit?.isDescendant(of: control) == true, file: file, line: line)
    }

    private func activate(_ control: UIControl, in window: UIWindow) async {
        await reveal(control, in: window)
        assertHit(control, in: window)
        control.sendActions(for: .touchUpInside)
        await settle(window)
    }

    private func reveal(_ view: UIView, in window: UIWindow) async {
        var ancestor = view.superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                scroll.scrollRectToVisible(view.convert(view.bounds, to: scroll), animated: false)
                break
            }
            ancestor = current.superview
        }
        await settle(window)
    }

    private func show(_ controller: UIViewController, category: UIContentSizeCategory) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        window.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = category }
        window.traitCollection.performAsCurrent {
            window.rootViewController = FearlessNavigationController(rootViewController: controller)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }
        return window
    }

    private func settle(_ window: UIWindow) async {
        try? await Task.sleep(nanoseconds: 100_000_000)
        for _ in 0 ..< 60 {
            window.layoutIfNeeded()
            if !descendants(window).contains(where: { view in
                (view.layer.animationKeys() ?? []).contains {
                    $0.hasPrefix("bounds") || $0.hasPrefix("position") || view.layer
                        .animation(forKey: $0) is CATransition
                }
            }) { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Export presentation animations did not settle")
    }

    private func isVisible(_ view: UIView) -> Bool {
        guard !view.isHidden, view.alpha > 0 else { return false }
        return view.superview.map { isVisible($0) } ?? true
    }

    private func close(_ window: UIWindow) { window.isHidden = true; window.rootViewController = nil }
    private func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap { descendants($0) } }

    private func capture(_ window: UIWindow, name: String) {
        let image = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        })
        image.name = "export-generic-" + (FWAppearance.exportGenericRestyled ? "adaptive-" : "rollback-") + name
        image.lifetime = .keepAlways
        add(image)
        let text = descendants(window).compactMap { view -> String? in
            guard let label = view as? UILabel else { return nil }
            return "text=\(label.text ?? ""); font=\(label.font.fontName); size=\(label.font.pointSize); frame=\(label.convert(label.bounds, to: window)); fitting=\(label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)))"
        }.joined(separator: "\n")
        let metrics = XCTAttachment(string: text)
        metrics.name = "export-generic-metrics-" + name
        metrics.lifetime = .keepAlways
        add(metrics)
    }
}
