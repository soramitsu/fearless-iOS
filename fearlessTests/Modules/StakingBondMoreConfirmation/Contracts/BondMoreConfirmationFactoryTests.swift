import SoraFoundation
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class BondMoreConfirmationFactoryTests: XCTestCase {
    let english = Locale(identifier: "en_US")
    let german = Locale(identifier: "de_DE")

    func testRelayReviewKeepsExactWalletNameAddressAndAmount() throws {
        let f = BondMoreConfirmationFixture(); let factory = f.factory(.relay)
        let model = try XCTUnwrap(factory.createViewModel(account: f.data.wallet, amount: f.amount, state: f.relay(), locale: english, priceData: nil))
        XCTAssertEqual(model.accountViewModel?.title, f.data.wallet.name)
        XCTAssertEqual(model.accountViewModel?.subtitle, f.data.wallet.fetch(for: f.data.asset.chain.accountRequest())?.toAddress())
        XCTAssertTrue(try XCTUnwrap(model.amountViewModel?.title).contains("12.34"))

    }

    func testPoolReviewKeepsTheExplicitApprovedAmount() throws {
        let f = BondMoreConfirmationFixture(); let factory = f.factory(.pool)
        let model = try XCTUnwrap(factory.createViewModel(account: f.data.wallet, amount: Decimal(9876) / 100, state: f.pool(), locale: english, priceData: nil))
        XCTAssertEqual(model.accountViewModel?.title, f.data.wallet.name)
        XCTAssertTrue(try XCTUnwrap(model.amountViewModel?.title).contains("98.76"))
        XCTAssertTrue(try XCTUnwrap(model.amount).value(for: english).amountTitle.string.contains("98.76"))

    }

    func testPoolFactoryRejectsAStateFromAnotherFlow() throws {
        let f = BondMoreConfirmationFixture(); let factory = f.factory(.pool)
        XCTAssertNil(try factory.createViewModel(account: f.data.wallet, amount: f.amount, state: f.relay(), locale: english, priceData: nil))
    }

    func testAllFactoryAmountsUseRequestedLocaleWithoutChangingValue() throws {
        for mode in [BondMoreConfirmationFixture.Mode.relay, .pool] {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode); let factory = f.factory(mode)
            let en = try XCTUnwrap(factory.createViewModel(account: f.data.wallet, amount: f.amount, state: h.state, locale: english, priceData: nil))
            let de = try XCTUnwrap(factory.createViewModel(account: f.data.wallet, amount: f.amount, state: h.state, locale: german, priceData: nil))
            XCTAssertTrue(try XCTUnwrap(en.amountViewModel?.title).contains("12.34"))
            XCTAssertTrue(try XCTUnwrap(de.amountViewModel?.title).contains("12,34"))
            XCTAssertEqual(en.accountViewModel?.subtitle, de.accountViewModel?.subtitle)
        }
    }

    func testStoredStakeResourcesRenderTheSameAmountInBothLocales() throws {
        for mode in [BondMoreConfirmationFixture.Mode.relay, .pool] {
            let f = BondMoreConfirmationFixture(); let h = try f.handle(mode); let factory = f.factory(mode)
            let model = try XCTUnwrap(factory.createViewModel(account: f.data.wallet, amount: f.amount, state: h.state, locale: english, priceData: nil))
            let resource = try XCTUnwrap(model.amount)
            XCTAssertTrue(resource.value(for: english).amountTitle.string.contains("12.34"))
            XCTAssertTrue(resource.value(for: german).amountTitle.string.contains("12,34"))
        }
    }
}
