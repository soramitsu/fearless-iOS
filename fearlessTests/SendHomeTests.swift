import BigInt
import RobinHood
import SoraFoundation
import SSFModels
import SSFQRService
import XCTest

@testable import fearless

private enum SendHomeFixtures {
    static let english = Locale(identifier: "en")

    static func chain(_ name: String, coins: [AssetModel]) -> ChainModel {
        CovHSendFixtures.chain(id: "send-home-\(name.lowercased())", name: name, assets: coins)
    }

    static func coin(_ symbol: String, price: String? = nil, precision: UInt16 = 6) -> AssetModel {
        let priceId = price.map { _ in "send-home-\(symbol)-\(UUID().uuidString)" }
        if let price, let priceId {
            CovJSelFixture.registerPrice(price, priceId: priceId, currency: Currency.defaultCurrency())
        }
        return CovDFixtures.asset(id: "send-home-\(symbol)", symbol: symbol, precision: precision, priceId: priceId)
    }

    static func info(_ free: BigUInt, frozen: BigUInt = 0) -> AccountInfo {
        AccountInfo(nonce: 0, consumers: 0, providers: 1, data: AccountData(free: free, reserved: 0, frozen: frozen))
    }

    /// Alpha holds AAA (worth 20) and BBB (no price); Beta holds CCC (worth 100); DDD is empty and EEE is locked.
    /// `closed` adds a coin on a network this version cannot send from.
    static func snapshot(contacts: [Contact] = [], closed: BigUInt? = nil) throws -> SendHomeSnapshot {
        let alpha = chain("Alpha", coins: [coin("AAA", price: "2"), coin("BBB"), coin("DDD", price: "9")])
        let beta = chain("Beta", coins: [coin("CCC", price: "1"), coin("EEE", price: "50")])
        let assets = alpha.chainAssets + beta.chainAssets
        let unsendable = chain("Closed", coins: [coin("ZZZ"), coin("CLOSED"), coin("YYY")]).chainAssets
            .sorted { $0.asset.symbol < $1.asset.symbol }
        let amounts: [String: AccountInfo] = [
            "AAA": info(10_000_000), "BBB": info(7_000_000), "CCC": info(100_000_000),
            "DDD": info(0), "EEE": info(5_000_000, frozen: 5_000_000),
            "ZZZ": info(closed ?? 0), "CLOSED": info(closed ?? 0)
        ]
        return SendHomeSnapshot(
            wallet: CovDFixtures.wallet(),
            chainAssets: assets,
            unsendable: unsendable,
            accountInfos: Dictionary(uniqueKeysWithValues: (assets + unsendable).compactMap { asset in
                amounts[asset.asset.symbol].map { (asset.assetKey, $0) }
            }),
            contacts: contacts
        )
    }

    /// "to-alpha" works on Alpha, "to-both" on both networks, everything else nowhere.
    static func accepts(_ address: String, _ chain: ChainModel) -> Bool {
        address == "to-both" || address == "to-\(chain.name.lowercased())"
    }
}

final class SendHomeViewModelFactoryTests: XCTestCase {
    private let factory = SendHomeViewModelFactory()

    private func model(_ recipient: SendHomeRecipient, query: String = "", contacts: [Contact] = []) throws -> SendHomeViewModel {
        let snapshot = try SendHomeFixtures.snapshot(contacts: contacts)
        return factory.viewModel(
            coins: factory.coins(from: snapshot, locale: SendHomeFixtures.english), snapshot: snapshot,
            recipient: recipient, query: query, accepts: SendHomeFixtures.accepts
        )
    }

    func testOnlyCoinsThatCanBeSentAreListedMostValuableFirst() throws {
        let coins = factory.coins(from: try SendHomeFixtures.snapshot(), locale: SendHomeFixtures.english)
        XCTAssertEqual(coins.map(\.symbol), ["CCC", "AAA", "BBB"], "Empty and locked balances cannot be sent")
        XCTAssertEqual(coins.map(\.balanceText), ["100", "10", "7"])
        XCTAssertEqual(coins.map(\.fiat), [100, 20, nil])
        XCTAssertEqual(
            coins.first?.fiatText,
            CovJSelFixture.fiat(100, currency: Currency.defaultCurrency(), locale: SendHomeFixtures.english),
            "Amounts read as on the wallet home"
        )
        XCTAssertEqual(coins.first?.fiatText, "$100")
        XCTAssertNil(coins.last?.fiatText, "A coin without a price claims no value")
    }

    func testAmountsNeverShowMoreThanThereIs() {
        let text = { SendHomeViewModelFactory.amountText(Decimal(string: $0)!, locale: SendHomeFixtures.english) }
        XCTAssertEqual(text("1.99999"), "1.9999")
        XCTAssertEqual(text("0.123456789"), "0.12345678")
        XCTAssertEqual(text("1234567.5"), "1,234,567.5")
        XCTAssertEqual(text("0.000000001"), "<0.00000001", "A little is not nothing")
    }

    func testAnAddressKeepsTheCoinsOfTheNetworksThatAcceptIt() throws {
        XCTAssertEqual(try model(.none).recipientStatus, .empty)
        let alpha = try model(SendHomeRecipient(address: " to-alpha\n"))
        XCTAssertEqual(alpha.recipientStatus, .accepted(networks: ["Alpha"]))
        XCTAssertEqual(alpha.coins.map(\.symbol), ["AAA", "BBB"])
        let both = try model(SendHomeRecipient(address: "to-both"))
        XCTAssertEqual(both.recipientStatus, .accepted(networks: ["Alpha", "Beta"]))
        XCTAssertEqual(both.coins.count, 3)
    }

    func testAMistypedAddressIsNamedAndKeepsTheList() throws {
        let unknown = try model(SendHomeRecipient(address: "to-nowhere"))
        XCTAssertEqual(unknown.recipientStatus, .unknown)
        XCTAssertEqual(unknown.coins.count, 3)
        XCTAssertNil(unknown.placeholder)
    }

    func testAContactIsPaidOnlyOnItsOwnNetwork() throws {
        let contact = Contact(name: "Aiko", address: "to-both", chainId: "send-home-beta")
        let model = try model(SendHomeRecipient(contact: contact), contacts: [contact])
        XCTAssertEqual(model.recipientStatus, .accepted(networks: ["Beta"]))
        XCTAssertEqual(model.coins.map(\.symbol), ["CCC"])
    }

    func testSearchLooksAtCoinsAndNetworksWithinTheRecipientsCoins() throws {
        XCTAssertEqual(try model(.none, query: "bb").coins.map(\.symbol), ["BBB"])
        XCTAssertEqual(try model(.none, query: "BETA").coins.map(\.symbol), ["CCC"])
        let nothing = try model(SendHomeRecipient(address: "to-alpha"), query: "CCC")
        XCTAssertEqual(nothing.placeholder, .noSearchResults("CCC"))
        XCTAssertTrue(nothing.showsSearch, "The field that emptied the list stays reachable")
        XCTAssertFalse(try model(.none).showsSearch, "Three coins need no search")
    }

    func testEmptyListsSayWhy() throws {
        let full = try SendHomeFixtures.snapshot()
        let empty = SendHomeSnapshot(wallet: full.wallet, chainAssets: full.chainAssets, unsendable: [], accountInfos: [:], contacts: [])
        let nothing = factory.viewModel(
            coins: [], snapshot: empty, recipient: .none, query: "", accepts: SendHomeFixtures.accepts
        )
        XCTAssertEqual(nothing.placeholder, .noCoins)

        let betaOnly = factory.coins(from: full, locale: SendHomeFixtures.english).filter { $0.symbol == "CCC" }
        let mismatch = factory.viewModel(
            coins: betaOnly, snapshot: full, recipient: SendHomeRecipient(address: "to-alpha"), query: "",
            accepts: SendHomeFixtures.accepts
        )
        XCTAssertEqual(mismatch.placeholder, .noCoinsForRecipient)
        XCTAssertEqual(mismatch.recipientStatus, .accepted(networks: ["Alpha"]))
    }

    func testCoinsThisVersionCannotSendAreNamedOnlyWhenHeld() throws {
        let held = try SendHomeFixtures.snapshot(closed: 1)
        let model = factory.viewModel(
            coins: factory.coins(from: held, locale: SendHomeFixtures.english), snapshot: held, recipient: .none,
            query: "", accepts: SendHomeFixtures.accepts
        )
        XCTAssertEqual(model.unsendable, ["CLOSED", "ZZZ (Closed)"])
        XCTAssertEqual(model.coins.map(\.symbol), ["CCC", "AAA", "BBB"], "They are never offered")
        XCTAssertEqual(try self.model(.none).unsendable, [])
        XCTAssertEqual(SendHomeViewModelFactory.list(["A", "B"], locale: Locale(identifier: "ja_JP")), "A、B")
        XCTAssertEqual(SendHomeViewModelFactory.list(["A", "B"], locale: SendHomeFixtures.english), "A, B")
    }

    func testNetworksTheSendFormRefusesAreNotOffered() throws {
        let wallet = CovDFixtures.wallet()
        XCTAssertFalse(SendHomeAssembly.canSend(from: UniversalWalletRegistry.tairaChainModel, wallet: wallet))
        XCTAssertTrue(SendHomeAssembly.canSend(from: UniversalWalletRegistry.tonTestnetChainModel, wallet: wallet))
        XCTAssertTrue(SendHomeAssembly.canSend(from: CovDFixtures.soraChain(), wallet: wallet))
    }

    func testEveryLanguageHasTheScreensTexts() throws {
        let english = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let table = try XCTUnwrap(NSDictionary(contentsOfFile: english + "/Localizable.strings") as? [String: String])
        let keys = table.keys.filter { $0.hasPrefix("send.home.") }
        XCTAssertEqual(keys.count, 19)
        for language in ["en", "id", "ja", "pt-PT", "ru", "tr", "vi", "zh-Hans"] {
            for key in keys {
                XCTAssertNotEqual(PortfolioStrings.text(key, locale: Locale(identifier: language)), key, language)
            }
            XCTAssertEqual(
                SendHomeRecipientView.networksText(["A", "B", "C", "D", "E"], locale: Locale(identifier: language))
                    .components(separatedBy: CharacterSet.decimalDigits.inverted).joined(), "2", language
            )
        }
    }
}

final class SendHomeStoreSpy: SendHomeStoreProtocol {
    var onUpdate: ((Result<SendHomeSnapshot, Error>) -> Void)?
    private(set) var calls: [String] = []
    func resume() { calls.append("resume") }
    func suspend() { calls.append("suspend") }
}

private final class SendHomeRouterSpy: SendHomeRouterProtocol {
    var calls: [String] = []
    func showSend(from _: UIViewController, wallet _: MetaAccountModel, initialData: SendFlowInitialData) {
        switch initialData {
        case let .chainAsset(coin): calls.append("send \(coin.asset.symbol)")
        case let .transfer(coin, recipient): calls.append("send \(coin.asset.symbol) to \(recipient)")
        case let .address(address): calls.append("address \(address)")
        case let .soraMainnet(info): calls.append("sora \(info.address)")
        }
    }

    func showScanner(from _: UIViewController, output _: ScanQRModuleOutput) { calls.append("scan") }
    func showReceivePicker(from _: UIViewController, wallet _: MetaAccountModel, output _: SelectAssetModuleOutput) {
        calls.append("pick")
    }

    func showReceive(from _: UIViewController, wallet _: MetaAccountModel, chainAsset: ChainAsset) {
        calls.append("receive \(chainAsset.asset.symbol)")
    }

    func showNetworkTransfers(from _: UIViewController, wallet _: MetaAccountModel) { calls.append("networks") }
    func showMessage(_ message: String, from _: UIViewController, locale _: Locale) { calls.append(message) }
}

final class SendHomeViewControllerTests: XCTestCase {
    private var window: UIWindow?
    private let store = SendHomeStoreSpy()
    private let router = SendHomeRouterSpy()
    private let pasteboard = CovHSendPasteboard()

    override func tearDown() {
        CovDFixtures.tearDown(window)
        window = nil
        super.tearDown()
    }

    private final class RefusedPasteboard: PasteboardStringAccessing {
        private(set) var reads = 0
        let hasStrings = true
        var string: String? {
            get {
                reads += 1
                return nil
            }
            set {}
        }
    }

    private func screen(
        offersNetworkTransfers: Bool = false, pasteboard: PasteboardStringAccessing? = nil
    ) throws -> SendHomeViewController {
        let controller = SendHomeViewController(
            wallet: CovDFixtures.wallet(), store: store, router: router, accepts: SendHomeFixtures.accepts,
            offersNetworkTransfers: offersNetworkTransfers, pasteboard: pasteboard ?? self.pasteboard,
            localizationManager: LocalizationManager.shared
        )
        window = try CovDFixtures.host(FearlessNavigationController(rootViewController: controller))
        return controller
    }

    private func symbols(_ controller: SendHomeViewController) -> [String] {
        (0 ..< controller.tableView.numberOfRows(inSection: 0)).compactMap { row in
            (controller.tableView(controller.tableView, cellForRowAt: IndexPath(row: row, section: 0)) as? SendHomeCoinCell)?
                .symbolLabel.text
        }
    }

    private func tap(_ row: Int, in controller: SendHomeViewController) {
        controller.tableView(controller.tableView, didSelectRowAt: IndexPath(row: row, section: 0))
    }

    private func visibleTexts(in view: UIView) -> [String] {
        guard !view.isHidden else { return [] }
        return [(view as? UILabel)?.text].compactMap { $0 } + view.subviews.flatMap(visibleTexts)
    }

    func testChoosingACoinOpensTheSendFormWithTheRecipient() throws {
        let controller = try screen()
        XCTAssertEqual(store.calls, ["resume"])
        XCTAssertFalse(controller.header.placeholderView.isHidden, "Loading shows until the wallet was read")
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        XCTAssertEqual(symbols(controller), ["CCC", "AAA", "BBB"])
        XCTAssertTrue(controller.header.placeholderView.isHidden)
        XCTAssertTrue(controller.header.contactsView.isHidden)
        tap(0, in: controller)

        pasteboard.string = "  to-alpha "
        controller.header.recipientView.pasteButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(controller.header.recipientView.field.text, "to-alpha")
        XCTAssertEqual(controller.header.recipientView.statusLabel.text, "Alpha")
        XCTAssertEqual(symbols(controller), ["AAA", "BBB"])
        tap(1, in: controller)

        controller.header.recipientView.clearButton.sendActions(for: .touchUpInside)
        XCTAssertTrue(controller.recipient.isEmpty)
        tap(2, in: controller)
        XCTAssertEqual(router.calls, ["send CCC", "send BBB to to-alpha", "send BBB"])
    }

    func testTypingKeepsTheKeyboardWhileTheListChanges() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        let field = controller.header.recipientView.field
        XCTAssertTrue(field.becomeFirstResponder())
        let empty = controller.header.frame.height
        let mistyped = "to-alpha-with-far-too-many-letters"
        for text in ["to-", "to-alpha", mistyped] {
            field.text = text
            field.sendActions(for: .editingChanged)
            controller.view.layoutIfNeeded()
            XCTAssertTrue(field.isFirstResponder, text)
        }
        XCTAssertEqual(controller.recipient.address, mistyped)
        XCTAssertGreaterThan(controller.header.frame.height, empty, "The header makes room for the message")
        XCTAssertEqual(symbols(controller).count, 3)
    }

    func testAnAddressIsNotCalledWrongWhileItIsBeingTyped() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        let view = controller.header.recipientView
        XCTAssertEqual(view.field.keyboardType, .asciiCapable, "A romaji keyboard would turn an address into kana")
        view.textFieldDidBeginEditing(view.field)
        view.field.text = "0xd8dA6BF2"
        view.field.sendActions(for: .editingChanged)
        XCTAssertTrue(view.statusRow.isHidden)
        view.textFieldDidEndEditing(view.field)
        XCTAssertFalse(view.statusRow.isHidden, "Leaving the field with half an address says so")

        view.textFieldDidBeginEditing(view.field)
        view.field.text = String(repeating: "z", count: 40)
        view.field.sendActions(for: .editingChanged)
        XCTAssertFalse(view.statusRow.isHidden, "A full-length address no network takes is wrong at once")
    }

    func testTheWholeWarningAboutAnAddressIsReadable() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        let view = controller.header.recipientView
        view.field.text = "to-nowhere"
        view.field.sendActions(for: .editingChanged)
        controller.view.layoutIfNeeded()
        let label = view.statusLabel
        let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
        XCTAssertGreaterThan(needed, label.font.lineHeight * 1.5, "This text takes more than one line")
        XCTAssertGreaterThanOrEqual(label.bounds.height, needed - 0.5)
        XCTAssertEqual(controller.header.frame.maxY, controller.tableView.rectForRow(at: IndexPath(row: 0, section: 0)).minY, accuracy: 1)
    }

    func testAListOfNetworksOverTwoLinesKeepsItsIcon() throws {
        let controller = try screen()
        let view = controller.header.recipientView
        let networks = ["Polkadot", "Polkadot AssetHub", "Polkadot BridgeHub", "Polkadot Coretime", "Polkadot People"]
        view.show(
            recipient: SendHomeRecipient(address: "to-alpha"), status: .accepted(networks: networks),
            locale: Locale(identifier: "ja")
        )
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let icon = try XCTUnwrap(view.statusRow.arrangedSubviews.first as? UIImageView)
        XCTAssertGreaterThan(view.statusLabel.bounds.height, view.statusLabel.font.lineHeight * 1.5, "Two lines")
        XCTAssertGreaterThanOrEqual(icon.bounds.width, icon.intrinsicContentSize.width - 0.5)
    }

    func testTheScreenIsNeverOneVoiceOverElement() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        XCTAssertFalse(controller.tableView.isAccessibilityElement)
        store.onUpdate?(.success(SendHomeSnapshot(
            wallet: CovDFixtures.wallet(), chainAssets: [], unsendable: [], accountInfos: [:], contacts: []
        )))
        XCTAssertEqual(controller.tableView.numberOfRows(inSection: 0), 0)
        XCTAssertFalse(controller.tableView.isAccessibilityElement)
    }

    func testContactsFillTheRecipientAndASecondTapTakesItBack() throws {
        let contacts = [
            Contact(name: "Aiko", address: "to-both", chainId: "send-home-beta"),
            Contact(name: "Ben", address: "to-alpha", chainId: "send-home-alpha")
        ]
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot(contacts: contacts)))
        let buttons = controller.header.contactsView.buttons
        XCTAssertEqual(buttons.map(\.accessibilityLabel), ["Aiko, Beta", "Ben, Alpha"])
        buttons[0].sendActions(for: .touchUpInside)
        XCTAssertEqual(symbols(controller), ["CCC"])
        XCTAssertEqual(controller.header.recipientView.statusLabel.text, "Aiko · Beta")
        XCTAssertEqual(buttons.map(\.isSelected), [true, false])

        store.onUpdate?(.success(try SendHomeFixtures.snapshot(contacts: [contacts[1]])))
        XCTAssertNil(controller.recipient.contact, "A deleted contact no longer names the address")
        controller.header.contactsView.buttons[0].sendActions(for: .touchUpInside)
        controller.header.contactsView.buttons[0].sendActions(for: .touchUpInside)
        XCTAssertTrue(controller.recipient.isEmpty)
    }

    func testScannedCodes() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        controller.header.recipientView.scanButton.sendActions(for: .touchUpInside)
        controller.didFinishWith(scanType: .qrInfo(.cex(CexQRInfo(address: "to-alpha"))))
        XCTAssertEqual(symbols(controller), ["AAA", "BBB"])
        controller.didFinishWith(scanType: .qrInfo(.sora(SoraQRInfo(
            address: "sora-address", rawPublicKey: Data(), username: "", assetId: "xor", amount: nil
        ))))
        controller.didFinishWith(scanType: .walletConnect("wc:1"))
        XCTAssertEqual(router.calls.prefix(2), ["scan", "sora sora-address"])
        XCTAssertEqual(router.calls.count, 3, "A code for an app is explained, not swallowed")
        XCTAssertEqual(controller.recipient.address, "to-alpha")
    }

    func testEmptyFailedAndMismatchedListsOfferTheNextStep() throws {
        let controller = try screen()
        let action = controller.header.placeholderView.actionButton
        store.onUpdate?(.failure(SendHomeStoreError.catalogUnavailable))
        XCTAssertFalse(action.isHidden)
        action.sendActions(for: .touchUpInside)
        XCTAssertEqual(store.calls, ["resume", "resume"])
        XCTAssertTrue(action.isHidden, "Loading has nothing to press")

        let full = try SendHomeFixtures.snapshot()
        store.onUpdate?(.success(SendHomeSnapshot(
            wallet: full.wallet, chainAssets: full.chainAssets, unsendable: [], accountInfos: [:], contacts: []
        )))
        XCTAssertTrue(controller.header.coinsTitleLabel.isHidden)
        action.sendActions(for: .touchUpInside)
        controller.assetSelection(didCompleteWith: full.chainAssets.first, contextTag: nil)
        controller.assetSelection(didCompleteWith: nil, contextTag: nil)
        XCTAssertEqual(router.calls.count, 2)
        XCTAssertEqual(router.calls.first, "pick")

        store.onUpdate?(.success(full))
        store.onUpdate?(.failure(SendHomeStoreError.catalogUnavailable))
        XCTAssertEqual(symbols(controller).count, 3, "A failed refresh keeps the coins that were read")

        pasteboard.string = " \n"
        controller.header.recipientView.pasteButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(router.calls.count, 3, "An empty clipboard is explained")
        XCTAssertTrue(controller.recipient.isEmpty)
    }

    func testRefusingToShareTheClipboardIsNotReportedAsAnEmptyOne() throws {
        let refused = RefusedPasteboard()
        let controller = try screen(pasteboard: refused)
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        let calls = router.calls.count
        controller.header.recipientView.pasteButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(router.calls.count, calls)
        XCTAssertEqual(refused.reads, 1, "Reading again would ask again")
        XCTAssertTrue(controller.recipient.isEmpty)
    }

    func testCoinsThatCannotBeSentAreExplainedUnderTheListOrInItsPlace() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        XCTAssertNil(controller.noteView.label.text)
        let held = try SendHomeFixtures.snapshot(closed: 1)
        store.onUpdate?(.success(held))
        let note = try XCTUnwrap(controller.noteView.label.text)
        XCTAssertTrue(note.contains("ZZZ (Closed)"), note)

        store.onUpdate?(.success(SendHomeSnapshot(
            wallet: held.wallet, chainAssets: [], unsendable: held.unsendable, accountInfos: held.accountInfos, contacts: []
        )))
        XCTAssertEqual(controller.header.placeholderView.messageLabel.text, note, "A full wallet is not called empty")
        XCTAssertNil(controller.noteView.label.text)
    }

    func testAPastedBitcoinLinkBecomesItsAddress() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot()))
        pasteboard.string = "bitcoin:\(WalletAddressQRMatcherTests.bitcoin)?amount=0.01"
        controller.header.recipientView.pasteButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(controller.recipient.address, WalletAddressQRMatcherTests.bitcoin)
    }

    func testTheScreenNeverShowsDeadRoutesOrEngineeringText() throws {
        let controller = try screen()
        store.onUpdate?(.success(try SendHomeFixtures.snapshot(contacts: [
            Contact(name: "Aiko", address: "to-both", chainId: "send-home-beta")
        ])))
        controller.view.layoutIfNeeded()
        XCTAssertTrue(controller.header.networkTransfersButton.isHidden)
        let texts = visibleTexts(in: controller.view)
        XCTAssertTrue(texts.contains("CCC"))
        let forbidden = [
            "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-", "[0-9a-fA-F]{32}", "AssetKey", "XCM", "Substrate", "canonical", "registry",
            "adapter", "pallet", "submission", "[Rr]eviewed", "[Rr]etired", "[Rr]oute", "[Pp]rovider", "^send\\.home"
        ]
        for text in texts {
            for pattern in forbidden {
                XCTAssertNil(text.range(of: pattern, options: .regularExpression), "\(pattern) in: \(text)")
            }
        }
    }

    func testNetworkTransfersAreOfferedOnlyWhenTheVersionHasThem() throws {
        let controller = try screen(offersNetworkTransfers: true)
        XCTAssertFalse(controller.header.networkTransfersButton.isHidden)
        controller.header.networkTransfersButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(router.calls, ["networks"])
    }
}

private final class SendHomeBalances: AccountInfoFetchingProtocol {
    var infos: [AssetKey: AccountInfo] = [:]
    private(set) var reads = 0

    func fetch(for assets: [ChainAsset], wallet _: MetaAccountModel, completionBlock: @escaping ([ChainAsset: AccountInfo?]) -> Void) {
        reads += 1
        completionBlock(Dictionary(uniqueKeysWithValues: assets.map { ($0, infos[$0.assetKey]) }))
    }

    func fetch(for asset: ChainAsset, accountId _: AccountId, completionBlock: @escaping (ChainAsset, AccountInfo?) -> Void) {
        completionBlock(asset, infos[asset.assetKey])
    }

    func fetch(for asset: ChainAsset, accountId _: AccountId) async throws -> (ChainAsset, AccountInfo?) { (asset, nil) }
    func fetch(for _: [ChainAsset], wallet _: MetaAccountModel) async throws -> [ChainAsset: AccountInfo?] { [:] }
    func fetchByUniqKey(for _: [ChainAsset], wallet _: MetaAccountModel) async throws -> [ChainAssetKey: AccountInfo?] { [:] }
}

final class SendHomeStoreTests: XCTestCase {
    private let balances = SendHomeBalances()
    private let eventCenter = EventCenter()

    private func store(
        wallet: MetaAccountModel, catalog: Result<[ChainAsset], Error>?, savedContacts: [Contact] = []
    ) throws -> SendHomeStore {
        let contactMapper: CodableCoreDataMapper<Contact, CDContact> =
            CodableCoreDataMapper(entityIdentifierFieldName: "address")
        let contacts: CoreDataRepository<Contact, CDContact> = SubstrateStorageTestFacade()
            .createRepository(filter: nil, sortDescriptors: [], mapper: AnyCoreDataMapper(contactMapper))
        if !savedContacts.isEmpty {
            let save = contacts.saveOperation({ savedContacts }, { [] })
            OperationQueue().addOperations([save], waitUntilFinished: true)
            try save.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
        }
        return SendHomeStore(
            wallet: wallet, chainAssetFetching: CovJSelChainAssetFetchingStub(result: catalog),
            accountInfoFetching: balances, contactRepository: AnyDataProviderRepository(contacts),
            balanceSubscription: CovJMxWalletBalanceAdapter(), eventCenter: eventCenter,
            operationQueue: OperationQueue(), canSend: { chain, _ in chain.name != "Closed" }, settleTime: 0.01
        )
    }

    func testReadsStoredBalancesAndFollowsChangesOnlyWhileShown() throws {
        let wallet = CovDFixtures.wallet()
        let coin = try XCTUnwrap(SendHomeFixtures.chain("Gamma", coins: [SendHomeFixtures.coin("GGG")]).chainAssets.first)
        balances.infos[coin.assetKey] = SendHomeFixtures.info(5)
        let store = try store(wallet: wallet, catalog: .success([coin]))
        var snapshots: [SendHomeSnapshot] = []
        store.onUpdate = { if case let .success(snapshot) = $0 { snapshots.append(snapshot) } }
        store.resume()
        XCTAssertTrue(CovDFixtures.spin(timeout: 20) { snapshots.count == 1 })
        XCTAssertEqual(snapshots.first?.accountInfos[coin.assetKey]?.data.free, 5)

        balances.infos[coin.assetKey] = SendHomeFixtures.info(8)
        // Many networks answer at once: one read follows.
        (0 ..< 20).forEach { _ in store.handle(result: .success([:])) }
        XCTAssertTrue(CovDFixtures.spin(timeout: 20) { snapshots.last?.accountInfos[coin.assetKey]?.data.free == 8 })
        XCTAssertLessThan(balances.reads, 8)

        store.suspend()
        CovDFixtures.spin(timeout: 0.3) { false }
        let reads = balances.reads
        store.handle(result: .success([:]))
        eventCenter.notify(with: PricesUpdated())
        CovDFixtures.spin(timeout: 0.3) { false }
        XCTAssertEqual(balances.reads, reads, "A hidden screen reads nothing")
    }

    func testContactsAreSortedAndLimitedToTheWalletsNetworks() throws {
        let coin = try XCTUnwrap(SendHomeFixtures.chain("Gamma", coins: [SendHomeFixtures.coin("GGG")]).chainAssets.first)
        let store = try store(wallet: CovDFixtures.wallet(), catalog: .success([coin]), savedContacts: [
            Contact(name: "Zoe", address: "zoe", chainId: coin.chain.chainId),
            Contact(name: "Elsewhere", address: "elsewhere", chainId: "send-home-hidden"),
            Contact(name: "aiko", address: "aiko", chainId: coin.chain.chainId)
        ])
        var names: [String]?
        store.onUpdate = { if case let .success(snapshot) = $0 { names = snapshot.contacts.map(\.name) } }
        store.resume()
        XCTAssertTrue(CovDFixtures.spin(timeout: 20) { names != nil })
        XCTAssertEqual(names, ["aiko", "Zoe"])
    }

    func testCoinsOnNetworksWithoutSendingAreKeptApart() throws {
        let open = SendHomeFixtures.chain("Open", coins: [SendHomeFixtures.coin("OOO")]).chainAssets
        let closed = SendHomeFixtures.chain("Closed", coins: [SendHomeFixtures.coin("ZZZ")]).chainAssets
        let store = try store(wallet: CovDFixtures.wallet(), catalog: .success(open + closed), savedContacts: [
            Contact(name: "Closed", address: "closed", chainId: "send-home-closed")
        ])
        var snapshot: SendHomeSnapshot?
        store.onUpdate = { if case let .success(value) = $0 { snapshot = value } }
        store.resume()
        XCTAssertTrue(CovDFixtures.spin(timeout: 20) { snapshot != nil })
        XCTAssertEqual(snapshot?.chainAssets.map(\.asset.symbol), ["OOO"])
        XCTAssertEqual(snapshot?.unsendable.map(\.asset.symbol), ["ZZZ"])
        XCTAssertEqual(snapshot?.contacts, [])
    }

    func testAnUnreadableCatalogIsReported() throws {
        for catalog in [nil, .failure(SendHomeStoreError.catalogUnavailable)] as [Result<[ChainAsset], Error>?] {
            let store = try store(wallet: CovDFixtures.wallet(), catalog: catalog)
            var failures = 0
            store.onUpdate = { if case .failure = $0 { failures += 1 } }
            store.resume()
            XCTAssertTrue(CovDFixtures.spin(timeout: 20) { failures == 1 })
        }
    }

    func testNetworksKeptApartUseTheirLastKnownBalance() throws {
        let suite = "send-home-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bitcoin = try CovHSendFixtures.bitcoin()
        let local = try XCTUnwrap(SendHomeFixtures.chain("Delta", coins: [SendHomeFixtures.coin("HHH")]).chainAssets.first)
        let stored: [ChainAsset: AccountInfo?] = [bitcoin: SendHomeFixtures.info(1), local: SendHomeFixtures.info(2)]
        let read = {
            SendHomeStore.accountInfos(
                stored: stored, chainAssets: [bitcoin, local], walletId: "send-home-wallet", userDefaults: defaults
            )
        }
        XCTAssertNil(read()[bitcoin.assetKey], "Account storage does not speak for Bitcoin")
        RemoteLastKnownBalanceStore.save(
            [bitcoin.chainAssetId: AccountInfo(ethBalance: 42)], chain: bitcoin.chain, walletId: "send-home-wallet",
            userDefaults: defaults
        )
        XCTAssertEqual(read()[bitcoin.assetKey]?.data.sendAvailable, 42)
        XCTAssertEqual(read()[local.assetKey]?.data.sendAvailable, 2)
    }
}

final class WalletAddressQRMatcherTests: XCTestCase {
    static let bitcoin = "bc1qslk39wvggqa0vl8nd6jckaz54dw3vk45c5w60m"
    private static let solana = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
    private static let ton = "UQDxAUFadQXDd3EXGa3TLF_EF66gMc9h3_aZ0j0zXNoIYUCc"

    func testPlainAddressesAndBitcoinLinks() {
        let accepted = [
            Self.bitcoin: Self.bitcoin, Self.solana: Self.solana, Self.ton: Self.ton, " \(Self.bitcoin)\n": Self.bitcoin,
            "bitcoin:\(Self.bitcoin)": Self.bitcoin,
            "BITCOIN:\(Self.bitcoin.uppercased())?AMOUNT=0.1&LABEL=X": Self.bitcoin.uppercased()
        ]
        for (code, address) in accepted { XCTAssertEqual(WalletAddressQRMatcher.address(in: code), address, code) }
        let refused = [
            "", "hello", "https://fearlesswallet.io", "bitcoin:", "bitcoin:?amount=1", "bitcoin:\(Self.solana)",
            "bitcoin:\(Self.bitcoin)?req-new=1", String(Self.bitcoin.dropLast()), String(Self.ton.dropLast()),
            // A token payment link names the token contract first. Paying that would lose the coins.
            "ethereum:0xdAC17F958D2ee523a2206206994597C13D831ec7/transfer?address=0x0&uint256=1",
            "solana:\(Self.solana)?memo=1", "wc:1@2"
        ]
        for code in refused { XCTAssertNil(WalletAddressQRMatcher.address(in: code), code) }
        let link = "ton://transfer/\(Self.ton)?text=memo"
        XCTAssertEqual(WalletAddressQRMatcher.address(in: " \(link)"), link, "The memo must not get lost on the way")
    }

    func testTheScannerReadsTheCodesReceiveShows() async throws {
        let service = WalletQRService()
        for address in [Self.bitcoin, Self.solana, Self.ton, "0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045"] {
            let image = try await service.generate(with: .address(address), qrSize: CGSize(width: 240, height: 240))
            for result in [try service.extractQrCode(from: image), try service.extractQrCode(from: address)] {
                guard case let .qrInfo(.cex(info)) = result else { return XCTFail(address) }
                XCTAssertEqual(info.address, address)
            }
        }
        XCTAssertThrowsError(try service.extractQrCode(from: "hello"))
    }
}

final class TonRecipientValidationTests: XCTestCase {
    private let recipient = "UQDnBF4JTFKHTYjulEJyNd4dstLGH1m51UrLdu01_tw4zz3r"

    func testATonRecipientIsCheckedLikeItsTransfer() throws {
        let account = try TonKeyDerivation.deriveAccount(
            mnemonic: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        )
        let chain = try XCTUnwrap(
            CrossChainReviewedRouteTests.registryChains().first { TonChainSelection.network(for: $0) == .mainnet }
        )
        XCTAssertThrowsError(try AddressFactory.accountId(from: recipient, chain: chain), "Substrate rules refuse every TON address")
        let wallet = AccountGenerator.generateMetaAccount(with: [ChainAccountModel(
            chainId: chain.chainId, accountId: account.accountHash, publicKey: account.publicKey,
            cryptoType: CryptoType.ed25519.rawValue, ethereumBased: false
        )])
        let validate = { AddressChainDefiner.validateUniversalAddress($0, for: chain, wallet: wallet) }
        XCTAssertEqual(validate(recipient), .valid(recipient))
        XCTAssertEqual(validate(" \(recipient)"), .valid(recipient))
        XCTAssertEqual(validate(account.addressNonBounceable), .sameAddress(account.addressNonBounceable))
        for refused in ["", account.testnetNonBounceable, String(recipient.dropLast()), WalletAddressQRMatcherTests.bitcoin,
                        "0:f101415a7505c377711719add32c5fc417aea031cf61dff699d23d335cda0861"] {
            XCTAssertEqual(validate(refused), .invalid(refused), refused)
        }
    }
}

final class SendTransferEntryTests: XCTestCase {
    func testPasteAndScanSitUnderTheAddressUntilThereIsOne() throws {
        let controller = UIViewController()
        let layout = SendViewLayout(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        controller.view = layout
        let window = try CovDFixtures.host(controller)
        defer { CovDFixtures.tearDown(window) }
        let search = layout.searchView
        XCTAssertTrue(layout.scanButton.isDescendant(of: search))
        XCTAssertEqual(search.textField.keyboardType, .asciiCapable, "A romaji keyboard would turn an address into kana")

        func isShown(_ view: UIView) -> Bool {
            var current: UIView? = view
            while let view = current, view !== layout {
                if view.isHidden { return false }
                current = view.superview
            }
            return current === layout
        }
        search.updateState(icon: nil)
        window.layoutIfNeeded()
        XCTAssertTrue(isShown(layout.scanButton))
        let emptyHeight = search.bounds.height

        layout.bind(viewModel: RecipientViewModel(address: "to-alpha", icon: nil, isValid: true, canEditing: true))
        CovDFixtures.spin { search.bounds.height < emptyHeight }
        XCTAssertFalse(isShown(layout.scanButton))
        XCTAssertLessThan(search.bounds.height, emptyHeight)
        XCTAssertGreaterThanOrEqual(search.bounds.height, 44)
    }

    func testPasteAndScanTitlesFitTheirButtonsInEveryLanguage() throws {
        for language in ["en", "id", "ja", "pt", "pt-PT", "ru", "tr", "vi", "zh-Hans"] {
            for width in [320.0, 402.0] {
                let controller = UIViewController()
                let layout = SendViewLayout(frame: CGRect(x: 0, y: 0, width: width, height: 844))
                layout.locale = Locale(identifier: language)
                layout.searchView.updateState(icon: nil)
                controller.view = layout
                let window = try CovDFixtures.host(controller, size: CGSize(width: width, height: 844))
                defer { CovDFixtures.tearDown(window) }
                let label = try XCTUnwrap(layout.scanButton.wrappingLabel)
                XCTAssertEqual(label.numberOfLines, 1)
                XCTAssertGreaterThan(label.bounds.width, 0)
                XCTAssertGreaterThanOrEqual(
                    label.bounds.width, label.intrinsicContentSize.width * label.minimumScaleFactor, "\(language) \(width)"
                )
                XCTAssertEqual(layout.scanButton.bounds.height, 56, accuracy: 0.5)
            }
        }
    }

    func testACoinWithARecipientTakesThePathOfATypedAddress() {
        let coin = CovHSendFixtures.chainAsset(chainName: "Send Home", assetUtility: true)
        let harness = CovHSendPresenterHarness(initialData: .transfer(coin, recipient: "recipient"))
        harness.load()
        XCTAssertEqual(harness.interactor.updated.map(\.assetKey), [coin.assetKey])
        XCTAssertEqual(harness.interactor.scamRequests, ["recipient"], "The scam list is asked about it")
        XCTAssertTrue(SendFlowInitialData.transfer(coin, recipient: "recipient").selectableAsset)
    }
}
