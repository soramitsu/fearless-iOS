import BigInt
import SoraFoundation
import SSFModels
import SSFQRService
import TonSwift
import XCTest
@testable import fearless

/// The memo of a TON payment and the payment links that carry one.
final class TonMemoTests: XCTestCase {
    private static let account = "UQDxAUFadQXDd3EXGa3TLF_EF66gMc9h3_aZ0j0zXNoIYUCc"
    private static let token = "0:b113a994b5024a16719f69139328eb759596c38a25f59028b146fecdc3621dfe"
    private static let otherToken = "0:" + String(repeating: "11", count: 32)

    // MARK: - Memo

    func testAnEmptyFieldSendsNoComment() throws {
        for text in ["", " ", "\n\t "] { XCTAssertNil(try TonMemo.comment(from: text)) }
    }

    func testSpacesAroundAMemoAreLeftOut() throws {
        XCTAssertEqual(try TonMemo.comment(from: "  1045 77\n"), "1045 77")
    }

    func testAMemoFitsInOneCell() throws {
        let longest = String(repeating: "7", count: 123)
        XCTAssertEqual(try TonMemo.comment(from: longest), longest)
        XCTAssertEqual(try TonMemo.comment(from: String(repeating: "語", count: 41))?.utf8.count, 123)
        for text in [longest + "7", String(repeating: "語", count: 42), "10\u{200B}45", "10\u{202E}45", "10\n45"] {
            XCTAssertThrowsError(try TonMemo.comment(from: text), text) {
                XCTAssertEqual($0 as? TonTransferRefusal, .memoInvalid)
            }
        }
    }

    func testACommentInABodyIsReadAndNothingElse() throws {
        func body(_ operation: Int, _ text: Data, spare: Bool = false) throws -> String {
            let builder = try Builder().store(int: operation, bits: 32).writeSnakeData(text)
            if spare { try builder.store(bit: 1) }
            return try builder.endCell().toBoc().base64EncodedString()
        }
        let long = String(repeating: "memo ", count: 80) + "end"
        XCTAssertEqual(TonMemo.text(inBody: try body(0, Data("104577".utf8))), "104577")
        XCTAssertEqual(TonMemo.text(inBody: try body(0, Data(long.utf8))), long, "A long comment runs over several cells")
        XCTAssertEqual(TonMemo.text(inBody: try body(0, Data("1\n2".utf8))), "1\\u{A}2")
        for other in [try body(0x0F8A_7EA5, Data("104577".utf8)), try body(0, Data()), try body(0, Data([0xFF, 0xFE])),
                      try body(0, Data("1".utf8), spare: true), "", "not base64"] {
            XCTAssertNil(TonMemo.text(inBody: other), other)
        }
    }

    // MARK: - Links

    func testALinkBringsItsMemoAndItsToken() throws {
        let cases: [(String, String?, String?)] = [
            ("ton://transfer/\(Self.account)", nil, nil),
            (" TON://Transfer/\(Self.account)/?text=1045%2077\n", "1045 77", nil),
            ("ton://transfer/\(Self.account)?amount=1000000&text=a%26b%3Dc&jetton=\(Self.token)", "a&b=c", Self.token),
            ("ton://transfer/\(Self.account)?text=&amount=5", nil, nil),
            ("ton://transfer/\(Self.account)?text=1+1&exp=1800000001", "1+1", nil)
        ]
        for (text, memo, token) in cases {
            let link = try XCTUnwrap(TonPaymentLink(text, now: Date(timeIntervalSince1970: 1_800_000_000)), text)
            XCTAssertEqual(link.address, Self.account, text)
            XCTAssertEqual(link.memo, memo, text)
            XCTAssertEqual(link.jetton, token, text)
        }
        for text in ["", Self.account, "bitcoin:x", "solana:x", "https://app.tonkeeper.com/transfer/\(Self.account)"] {
            XCTAssertNil(try TonPaymentLink(text), text)
        }
    }

    func testALinkThatCannotBePaidAsItAsksIsRefused() {
        let transfer = "ton://transfer/\(Self.account)"
        for text in [
            "ton:\(Self.account)", "ton://", "ton://transfer/", "ton://transfer/\(Self.account.dropLast())",
            "ton://collectible/\(Self.account)", "\(transfer)?bin=te6cck", "\(transfer)?init=te6cck",
            "\(transfer)?text=1&bin=te6cck", "\(transfer)?text=1&text=2", "\(transfer)?text=%ZZ",
            "\(transfer)?exp=1800000000", "\(transfer)?exp=soon", "\(transfer)?jetton=USDT"
        ] {
            XCTAssertThrowsError(try TonPaymentLink(text, now: Date(timeIntervalSince1970: 1_800_000_000)), text) {
                XCTAssertEqual($0 as? TonTransferRefusal, .linkUnsupported, text)
            }
        }
        XCTAssertThrowsError(try TonPaymentLink("\(transfer)?text=\(String(repeating: "7", count: 124))")) {
            XCTAssertEqual($0 as? TonTransferRefusal, .memoInvalid)
        }
    }

    func testTheScannerKeepsTheMemoOfALink() throws {
        let link = "ton://transfer/\(Self.account)?text=104577"
        guard case let .qrInfo(.cex(info)) = try WalletQRService().extractQrCode(from: link) else {
            return XCTFail("A TON link must reach the send form")
        }
        XCTAssertEqual(try TonPaymentLink(info.address)?.memo, "104577")
    }

    func testTheSendTabHandsTheWholeLinkOn() {
        let link = "ton://transfer/\(Self.account)?text=104577"
        let recipient = SendHomeRecipient(address: " \(link)")
        XCTAssertEqual(recipient.address, Self.account)
        XCTAssertEqual(recipient.sendText, link)
        XCTAssertEqual(SendHomeRecipient(address: Self.account).sendText, Self.account)
    }

    // MARK: - Send form

    func testALinkedMemoIsQuotedAndConfirmed() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged("ton://transfer/\(Self.account)?text=104577")
        try quoteAndContinue(fixture)
        XCTAssertEqual(fixture.view.memo, "104577")
        XCTAssertEqual(fixture.view.recipientAddress, Self.account)
        XCTAssertEqual(fixture.interactor.memos.last ?? nil, "104577")
        XCTAssertEqual(try confirmed(fixture).comment, "104577")
        XCTAssertEqual(try confirmed(fixture).receiver, Self.account)
    }

    func testAPaymentWithoutAMemoCarriesNoComment() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged(Self.account)
        fixture.presenter.didEditMemo("  ")
        fixture.presenter.updateMemo()
        try quoteAndContinue(fixture)
        XCTAssertEqual(fixture.view.memo, "", "The field is there, and empty")
        XCTAssertEqual(fixture.interactor.memos.compactMap { $0 }, [])
        XCTAssertNil(try confirmed(fixture).comment)
    }

    func testATypedMemoStaysAndALinkedOneLeavesWithItsAddress() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged("ton://transfer/\(Self.account)?text=104577")
        fixture.presenter.searchTextDidChanged("another")
        try quoteAndContinue(fixture)
        XCTAssertNil(try confirmed(fixture).comment, "The memo belonged to the first address")

        fixture.presenter.didEditMemo("88")
        fixture.presenter.searchTextDidChanged(Self.account)
        try quoteAndContinue(fixture)
        XCTAssertEqual(try confirmed(fixture).comment, "88")
    }

    func testAnEditedMemoNeedsANewFee() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged(Self.account)
        try quoteAndContinue(fixture)
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        fixture.presenter.didEditMemo("104577")
        fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.router.confirmations.count, 1, "The fee on the screen was for a payment without a memo")
        XCTAssertEqual(fixture.interactor.memos.last ?? nil, "104577")
    }

    func testAMemoThatCannotBeSentStopsThePayment() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged(Self.account)
        fixture.presenter.didEditMemo(String(repeating: "7", count: 124))
        fixture.presenter.updateMemo()
        try quoteAndContinue(fixture)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertEqual(fixture.router.errors.last as? TonTransferRefusal, .memoInvalid)
    }

    func testARecipientThatNeedsAMemoIsPaidOnlyWithOne() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged(Self.account)
        fixture.presenter.updateAmount(1)
        fixture.presenter.didReceiveFee(result: .failure(TonTransferRefusal.memoRequired))
        XCTAssertEqual(fixture.router.errors.count, 1, "The reason is shown at once")
        fixture.presenter.didTapContinueButton()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertEqual(fixture.router.errors.last as? TonTransferRefusal, .memoRequired)

        fixture.presenter.didEditMemo("104577")
        fixture.presenter.updateMemo()
        try quoteAndContinue(fixture)
        XCTAssertEqual(try confirmed(fixture).comment, "104577")
    }

    func testALinkForAnotherTokenStopsThePayment() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged("ton://transfer/\(Self.account)?text=1&jetton=\(Self.token)")
        XCTAssertEqual(fixture.router.errors.last as? TonTransferRefusal, .linkAsksForAnotherToken)
        try quoteAndContinue(fixture)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)

        XCTAssertTrue(TonPaymentLink.isToken(Self.token, jetton(Self.token)))
        XCTAssertFalse(TonPaymentLink.isToken(Self.token, jetton(Self.otherToken)))
    }

    func testALinkThatCannotBeUsedChangesNothing() throws {
        let fixture = try form()
        fixture.presenter.searchTextDidChanged(Self.account)
        fixture.presenter.searchTextDidChanged("ton://transfer/\(Self.account)?bin=te6cck")
        XCTAssertEqual(fixture.router.errors.last as? TonTransferRefusal, .linkUnsupported)
        try quoteAndContinue(fixture)
        XCTAssertEqual(try confirmed(fixture).receiver, Self.account)
        XCTAssertNil(try confirmed(fixture).comment)
    }

    func testOtherNetworksHaveNoMemo() throws {
        let fixture = try SendPresenterFixture()
        fixture.loadBalance(1000)
        fixture.presenter.searchTextDidChanged("recipient")
        fixture.presenter.didEditMemo("104577")
        try quoteAndContinue(fixture)
        XCTAssertNil(fixture.view.memo)
        XCTAssertNil(try confirmed(fixture).comment)
    }

    /// The field opens for TON only, reports what is typed, asks for a new fee when typing ends, and shows a linked memo.
    @MainActor
    func testTheMemoFieldReportsWhatIsTypedAndShowsWhatCameWithALink() throws {
        let fixture = try SendControllerFixture()
        let window = try fixture.present()
        defer { window.isHidden = true }
        let field = fixture.view.rootView.memoView.textField
        XCTAssertTrue(fixture.view.rootView.memoView.isHidden)
        fixture.view.didReceive(memo: "104577")
        XCTAssertFalse(fixture.view.rootView.memoView.isHidden)
        XCTAssertEqual(field.text, "104577")
        XCTAssertEqual(fixture.output.actions.filter { $0.hasPrefix("memo") }, [], "Nobody typed that")

        field.text = "88"
        field.sendActions(for: .editingChanged)
        XCTAssertEqual(fixture.output.actions.filter { $0.hasPrefix("memo") }, ["memo 88"])
        let quoted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.output.actions.contains("memo fee")
        }, object: nil)
        wait(for: [quoted], timeout: 5)
        fixture.view.didReceive(memo: nil)
        XCTAssertTrue(fixture.view.rootView.memoView.isHidden)
    }

    /// Every word fits on a small phone in every language, also with large type. The pictures are kept with the test.
    @MainActor
    func testTheMemoFieldFitsInEveryLanguage() {
        for language in ["en", "ja", "ru", "vi", "id", "pt-PT", "tr", "zh-Hans"] {
            for size in [UIContentSizeCategory.large, .accessibilityLarge] {
                let view = SendMemoView(), locale = Locale(identifier: language)
                view.locale = locale
                view.updateTypography(locale: locale, traits: UITraitCollection(preferredContentSizeCategory: size))
                view.textField.text = "104577"
                view.backgroundColor = .black
                let fitting = view.systemLayoutSizeFitting(
                    CGSize(width: 288, height: UIView.layoutFittingCompressedSize.height),
                    withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
                )
                view.frame = CGRect(origin: .zero, size: fitting)
                view.layoutIfNeeded()
                for label in [view.titleLabel, view.hintLabel] {
                    let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                    XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, needed.height, "\(language) \(label.text ?? "")")
                    XCTAssertLessThanOrEqual(label.frame.maxX, 276.5, language)
                }
                XCTAssertGreaterThanOrEqual(view.textField.bounds.height, 44)
                let picture = XCTAttachment(image: UIGraphicsImageRenderer(bounds: view.bounds).image { context in
                    view.layer.render(in: context.cgContext)
                })
                picture.name = "memo-field-\(language)-\(size == .large ? "normal" : "large")"
                picture.lifetime = .keepAlways
                add(picture)
            }
        }
    }

    /// The whole send form with a memo from a link, as a picture.
    @MainActor
    func testTheSendFormShowsTheMemoUnderTheRecipient() throws {
        let fixture = try SendControllerFixture()
        let window = try fixture.present()
        defer { window.isHidden = true }
        fixture.bindValidTransfer()
        fixture.view.didReceive(memo: "104577")
        window.layoutIfNeeded()
        let form = fixture.view.rootView
        let memo = form.memoView.convert(form.memoView.bounds, to: form)
        let recipient = form.searchView.convert(form.searchView.bounds, to: form)
        XCTAssertGreaterThanOrEqual(memo.minY, recipient.maxY)
        XCTAssertEqual(memo.width, recipient.width, accuracy: 0.5)
        let settled = expectation(description: "drawn")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        let picture = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        })
        picture.name = "send-form-memo"
        picture.lifetime = .keepAlways
        add(picture)
    }

    // MARK: - Review

    @MainActor
    func testTheReviewShowsTheWholeMemoBeforeSigning() {
        let memo = String(repeating: "7", count: 123)
        let asset = jetton(Self.token)
        let factory = WalletSendConfirmViewModelFactory(
            amountFormatterFactory: AssetBalanceFormatterFactory(), assetInfo: asset.asset.displayInfo(with: nil)
        )
        func model(_ memo: String?) -> WalletSendConfirmViewModel {
            factory.buildViewModel(parameters: WalletSendConfirmViewModelFactoryParameters(
                amount: 1, senderAccountViewModel: nil, receiverAccountViewModel: nil, assetBalanceViewModel: nil,
                tipRequired: false, tipViewModel: nil, feeViewModel: nil, wallet: AccountGenerator.generateMetaAccount(),
                locale: Locale(identifier: "en"), scamInfo: nil, assetModel: asset.asset, chain: asset.chain, memo: memo
            ))
        }
        for language in ["en", "ja", "ru"] {
            let layout = WalletSendConfirmViewLayout()
            layout.locale = Locale(identifier: language)
            layout.bind(confirmViewModel: model(memo))
            XCTAssertFalse(layout.memoView.isHidden)
            XCTAssertEqual(layout.memoView.valueTop.text, memo)
            XCTAssertEqual(layout.memoView.valueTop.numberOfLines, 0)
            XCTAssertEqual(layout.memoView.titleLabel.text, SendMemoView.title(for: layout.locale))
            layout.bind(confirmViewModel: model(nil))
            XCTAssertTrue(layout.memoView.isHidden)
        }
        let transfer = Transfer(chainAsset: asset, amount: 1, receiver: Self.account, tip: nil, appId: nil, comment: memo)
        XCTAssertEqual(SendConfirmTransferCall.transfer(transfer).comment, memo)
    }

    func testEveryRefusalIsExplainedInEveryLanguage() throws {
        let refusals: [TonTransferRefusal] = [.memoRequired, .memoInvalid, .linkUnsupported, .linkAsksForAnotherToken]
        let english = refusals.map { $0.toErrorContent(for: Locale(identifier: "en")) }
        XCTAssertEqual(Set(english.map(\.title)).count, refusals.count)
        for language in ["ja", "ru", "vi", "id", "pt-PT", "tr", "zh-Hans"] {
            for (refusal, original) in zip(refusals, english) {
                let content = refusal.toErrorContent(for: Locale(identifier: language))
                XCTAssertNotEqual(content.title, original.title, "\(language) \(refusal)")
                XCTAssertNotEqual(content.message, original.message, "\(language) \(refusal)")
            }
        }
    }

    // MARK: - Fixtures

    private func form() throws -> SendPresenterFixture {
        let fixture = try SendPresenterFixture(
            asset: SendPresenterFixture.chainAsset(chainId: "-239", symbol: "TON", precision: 9)
        )
        fixture.loadBalance(75_000_000_000)
        return fixture
    }

    private func jetton(_ address: String) -> ChainAsset {
        SendPresenterFixture.chainAsset(chainId: "-239", symbol: "USDT", precision: 6, assetId: address, utility: false)
    }

    private func quoteAndContinue(_ fixture: SendPresenterFixture) throws {
        fixture.presenter.updateAmount(1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.didTapContinueButton()
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    private func confirmed(_ fixture: SendPresenterFixture) throws -> Transfer {
        guard case let .transfer(transfer) = try XCTUnwrap(fixture.router.confirmations.last) else {
            throw XCTSkip("Not a plain transfer")
        }
        return transfer
    }
}
