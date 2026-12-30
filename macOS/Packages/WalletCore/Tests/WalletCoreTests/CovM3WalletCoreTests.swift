import Foundation
import Testing
@testable import WalletCore

@Suite("CovM3 identifiers and models")
struct CovM3WalletCoreTests {
    @Test func identifiersRoundTripAsPlainStrings() throws {
        let uuid = UUID()
        #expect(WalletID(uuid).description == uuid.uuidString)
        #expect(WalletID() != WalletID())

        let raw = "91b171bb"
        let chain = ChainID(rawValue: raw)
        #expect(chain == ChainID(raw))
        #expect(chain == "91b171bb")
        #expect(chain.description == "91b171bb")
        let encoded = try JSONEncoder().encode([chain])
        #expect(String(decoding: encoded, as: UTF8.self) == #"["91b171bb"]"#, "a chain id is encoded as a bare string")
        #expect(try JSONDecoder().decode([ChainID].self, from: encoded) == [chain])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([ChainID].self, from: Data("[7]".utf8)) }

        let asset = AssetID(chainID: chain, key: "asset:1984")
        #expect(asset.description == "91b171bb/asset:1984")
        #expect(!asset.isNative)
        #expect(AssetID.native(chain).isNative)
        #expect(AssetID.native(chain).description == "91b171bb/native")
    }

    @Test func everyStrengthOriginAndKeyTypeHasAName() {
        #expect(PasswordStrength.allCases.map(\.displayName) == ["Too short", "Weak", "Fair", "Strong"])
        #expect(PasswordStrength.weak < .strong)
        let origins: [WalletOrigin: String] = [
            .created: "Created on this Mac", .mnemonic: "Imported from recovery phrase", .seed: "Imported from raw seed",
            .json: "Imported from JSON backup", .watchOnly: "Watch-only"
        ]
        for (origin, name) in origins {
            #expect(origin.displayName == name)
        }
        #expect(CryptoType.sr25519.displayName == "Schnorrkel (sr25519, recommended)")
        #expect(CryptoType.ed25519.displayName == "Edwards (ed25519)")
        #expect(CryptoType.ecdsa.displayName == "ECDSA (secp256k1)")
    }

    @Test func backupsKnowWhenTheyNeedMoreThanTheWords() {
        let words = ["one", "two"]
        let standard = MnemonicBackup(words: words, options: .standard)
        #expect(!standard.needsDerivationDetails)
        #expect(standard.words == words)
        let custom = MnemonicBackup(words: words, options: DerivationOptions(substrateCryptoType: .ed25519))
        #expect(custom.needsDerivationDetails)
        let pathOnly = MnemonicBackup(words: words, options: DerivationOptions(substrateDerivationPath: "//polkadot"))
        #expect(pathOnly.needsDerivationDetails)
        let evm = MnemonicBackup(words: words, options: DerivationOptions(evmDerivationPath: "m/44'/60'/0'/0/1"))
        #expect(evm.needsDerivationDetails)
        #expect(DerivationOptions().evmDerivationPath == DerivationOptions.defaultEVMPath)

        let preview = WalletAddressPreview(substrate: "15oF", evm: nil)
        #expect(preview.substrate == "15oF")
        #expect(preview.evm == nil)
        #expect(preview != WalletAddressPreview(substrate: nil, evm: "0x1"))
    }

    @Test func currenciesBalancesPricesAndActivityKeepWhatTheyAreGiven() throws {
        #expect(FiatCurrency.all.map(\.id) == ["usd", "eur", "jpy", "gbp", "chf", "krw", "cny", "inr", "rub", "brl"])
        #expect(FiatCurrency.named("EUR") == .eur)
        #expect(FiatCurrency.named("xyz") == nil)
        #expect(FiatCurrency(code: "sek", symbol: "kr", name: "Swedish Krona").id == "sek")

        let chain = ChainID("eip155:1")
        let one = try #require(TokenAmount(units: "1", decimals: 18))
        let moment = Date(timeIntervalSince1970: 1_000)
        let balance = AssetBalance(assetID: .native(chain), total: one, transferable: one, locked: .zero(decimals: 18), updatedAt: moment)
        #expect(balance.updatedAt == moment)
        #expect(balance.locked.isZero)

        let price = AssetPrice(priceID: "ethereum", currency: .usd, value: 3_000, change24h: -2.5, updatedAt: moment)
        #expect(price.change24h == -2.5)
        #expect(price.currency == .usd)

        let item = ActivityItem(
            id: "a", walletID: WalletID(), assetID: .native(chain), direction: .selfTransfer, counterparty: nil,
            amount: one, fee: nil, timestamp: moment, status: .pending, hash: nil, explorerURL: nil, title: "Reward"
        )
        #expect(item.title == "Reward")
        let data = try JSONEncoder().encode(item)
        #expect(try JSONDecoder().decode(ActivityItem.self, from: data) == item)
        let page = ActivityPage(items: [item], unavailable: [chain: "Down"])
        #expect(page.unavailable[chain] == "Down")
        #expect(ActivityPage(items: []).unavailable.isEmpty)
        #expect(ActivityDirection(rawValue: "other") == .other)
        #expect(ActivityStatus(rawValue: "failed") == .failed)
    }

    @Test func amountsPadDescribeAndCompare() throws {
        let posix = Locale(identifier: "en_US_POSIX")
        let amount = try #require(TokenAmount(units: "125", decimals: 2))
        #expect(amount.description == "1.25")
        #expect("\(amount)" == "1.25")
        #expect(amount.formatted(maximumFractionDigits: 4, minimumFractionDigits: 4, locale: posix) == "1.2500")
        #expect(amount.formatted(maximumFractionDigits: 3, minimumFractionDigits: 9, locale: posix) == "1.250", "the minimum never exceeds the maximum")
        let whole = try #require(TokenAmount(units: "300", decimals: 2))
        #expect(whole.formatted(maximumFractionDigits: 2, minimumFractionDigits: 2, locale: posix) == "3.00")
        let tiny = try #require(TokenAmount(units: "1", decimals: 18))
        #expect(tiny.formatted(maximumFractionDigits: 0, locale: posix) == "< 1")
        #expect(tiny.formatted(maximumFractionDigits: 2, locale: posix) == "< 0.01")

        #expect(TokenAmount.compare("12", "12") == .orderedSame)
        #expect(TokenAmount.compare("12", "13") == .orderedAscending)
        #expect(TokenAmount.compare("19", "13") == .orderedDescending)
        #expect(TokenAmount.compare("9", "10") == .orderedAscending)
        #expect(TokenAmount.compare("100", "99") == .orderedDescending)
        #expect(TokenAmount(decimalString: "1.2500", decimals: 2, locale: posix)?.units == "125", "trailing zeros past the decimals are dropped")
        #expect(TokenAmount(decimalString: "1.255", decimals: 2, locale: posix) == nil, "more precision than the token has is refused")
    }
}
