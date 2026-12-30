import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// Every gallery screen rendered through `GalleryHost` in an offscreen
    /// window, with the content each state must show.
    @MainActor
    @Suite("Gallery screens")
    struct CovM1GalleryTests {
        /// The scenario the snapshot tool uses for each screen.
        static func scenario(for screen: GalleryScreen) -> PreviewScenario {
            switch screen.start {
            case .firstRun: return .firstRun
            case .locked: return .locked
            case .unlockedEmpty: return .emptyWalletList
            case .unlocked:
                switch screen {
                case .networks: return .balanceFailure
                case .polkaswap, .polkaswapReview: return .polkaswap
                case .sendProgress: return PreviewScenario(transferOutcome: .stallsAfterBroadcast)
                case .sendFailed: return .transferFailsAtInclusion
                case .sendOutcomeUnknown: return .transferOutcomeUnknown
                default: return .standard
                }
            }
        }

        static let readable: Set<GalleryScreen> = [.portfolio, .assets, .activity, .networks, .receive, .menuBarExtra, .lock]

        private func render(_ host: GalleryHost, size: CGSize = CGSize(width: 1280, height: 820)) async -> CovM1Window {
            let window = CovM1Window(host.view, size: size, bridgesScene: host.screen.presentation == .mainWindow)
            await window.pump(0.2)
            return window
        }

        @Test(arguments: GalleryScreen.allCases)
        func everyScreenRendersItsContent(_ screen: GalleryScreen) async throws {
            let host = try await CovM1Make.gallery(screen, scenario: Self.scenario(for: screen))
            let window = await render(host)
            defer { window.close() }
            let ideal = NSHostingController(rootView: host.view).sizeThatFits(in: CGSize(width: 1600, height: 1200))
            #expect(ideal.width > 100 && ideal.height > 100, "\(screen.rawValue) laid out to \(ideal)")
            // The other lanes' screens hold text fields whose elements can
            // overflow the stack when read offscreen; only this lane's are read.
            if Self.readable.contains(screen) {
                let snapshot = window.snapshot()
                #expect(snapshot.nodes.count > 3, "\(screen.rawValue) rendered almost nothing:\n\(snapshot.description)")
                #expect(snapshot.nodes.contains { $0.isButtonLike }, "\(screen.rawValue) has no control")
            }
            switch screen.presentation {
            case .mainWindow:
                #expect(host.app.route == (screen.start == .locked ? .locked : (screen.start == .unlocked ? .main : .onboarding)))
            case .sheet, .settings, .panel:
                #expect(host.app.route == .main)
            }
        }

        @Test func portfolioShowsTotalsHoldingsNetworksAndActivity() async throws {
            let host = try await CovM1Make.gallery(.portfolio, scenario: .standard)
            let window = await render(host)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("TOTAL BALANCE"))
            #expect(snapshot.labeled("Total balance")?.value == host.app.totalValueText)
            #expect(host.app.totalValueText.hasPrefix("$"))
            #expect(snapshot.has("Live · updated"))
            #expect(snapshot.has("Change in 24 hours"))
            #expect(snapshot.button("Send")?.enabled == true)
            #expect(snapshot.button("Receive") != nil)
            // The first seven catalog slots have named colours. XOR has no demo holdings.
            for symbol in ["DOT", "USDT", "USDC", "KSM", "ETH", "BNB"] {
                #expect(snapshot.has("\(symbol): $"), "\(symbol) is missing from the allocation")
            }
            #expect(snapshot.has("Other: $321.75"), "POL is in the eighth slot")
            // Top holdings: the five largest, the largest first.
            #expect(snapshot.button("DOT, Polkadot,")?.help == "Show DOT on Polkadot in Assets")
            #expect(snapshot.button("ETH, Ethereum,") != nil)
            #expect(snapshot.button("POL, Polygon,") == nil, "only five holdings are listed")
            // Every main network is synced; testnets stay out.
            for chain in ["SORA 2", "Polkadot", "Polkadot Asset Hub", "Kusama", "Kusama Asset Hub", "Ethereum", "BNB Smart Chain", "Polygon"] {
                #expect(snapshot.has("\(chain), Synced"), "\(chain) is not shown as synced")
            }
            #expect(!snapshot.has("Westend"))
            #expect(!snapshot.has("Back Up Now"), "the main wallet is backed up")
            // Recent activity: the newest six, the pending transfer first.
            #expect(snapshot.button("Sent,")?.label.contains("Pending") == true)
            #expect(snapshot.button("Staking reward,") != nil)
            // The sidebar names the wallet and reports the sync.
            #expect(snapshot.has("Up to date"))
            #expect(snapshot.nodes.contains { $0.title == "Wallet" && $0.value == "Main Wallet" })
            #expect(snapshot.button("Lock Fearless") != nil)
        }

        @Test func portfolioWithAFailingNetworkOffersARetry() async throws {
            let host = try await CovM1Make.gallery(.portfolio, scenario: .balanceFailure)
            let window = await render(host)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Kusama, Retry, Unavailable") || snapshot.has("Kusama, Unavailable"))
            #expect(snapshot.has("Live · 1 network unavailable"))
            #expect(snapshot.has("1 network unavailable"))
            #expect(snapshot.has("Polkadot, Synced"))
        }

        @Test func portfolioInPrivacyModeHidesAmounts() async throws {
            let host = try await CovM1Make.gallery(.portfolio, scenario: .standard) { $0.balancesHidden = true }
            let window = await render(host)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.labeled("Total balance")?.value == "Hidden")
            #expect(host.app.totalValueText == Money.mask)
            // Allocation parts keep their share and drop the amount.
            #expect(snapshot.nodes.contains { $0.label.hasPrefix("DOT: ") && $0.label.hasSuffix("%") && !$0.label.contains("$") })
            #expect(!snapshot.has("DOT: $"))
        }

        @Test func assetsUseTheEcosystemMenuWhenSpaceIsLimited() async throws {
            let host = try await CovM1Make.gallery(.assets, scenario: .standard)
            let window = await render(host, size: CGSize(width: 1160, height: 820))
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.nodes.contains {
                $0.role == "AXPopUpButton" && $0.label.contains("Filter by ecosystem") && $0.value == "All"
            })
        }

        @Test func assetsShowTheTableAndTheSelectedAssetsInspector() async throws {
            let host = try await CovM1Make.gallery(.assets, scenario: .standard)
            let window = await render(host, size: CGSize(width: 1640, height: 820))
            defer { window.close() }
            let snapshot = window.snapshot()
            let visibleRows = host.app.assetFilter.apply(to: host.app.portfolio.rows(for: host.app.selectedWallet)).count
            #expect(snapshot.has("\(visibleRows) assets"))
            #expect(window.tableRowCounts.contains(visibleRows))
            #expect(snapshot.has("DOT, Polkadot"))
            #expect(snapshot.nodes.contains { $0.role == "AXHeading" && $0.label == "Polkadot, DOT on Polkadot" })
            #expect(snapshot.has("Transferable, 750.5 DOT"))
            #expect(snapshot.has("Locked, 500 DOT"))
            #expect(snapshot.has("Total, 1,250.5 DOT"))
            #expect(snapshot.has("Type, Native token"))
            #expect(snapshot.has("Decimals, 10"))
            #expect(snapshot.has("Minimum balance, 1 DOT"))
            #expect(snapshot.has("Price, $4.12"))
            #expect(snapshot.has("Your Polkadot Address"))
            #expect(snapshot.has("QR code of the address"))
            #expect(snapshot.button("Hide This Asset") != nil)
            #expect(snapshot.button("Subscan")?.help == "Show this address in Subscan")
            #expect(snapshot.nodes.contains { $0.role == "AXRadioButton" && $0.label == "Ethereum & EVM" })
            #expect(snapshot.nodes.contains { $0.role == "AXCheckBox" && $0.label == "Hide zero balances" })
        }

        @Test func assetsWithAFailingNetworkAndTestnetsShowTheBannerAndTestnetRows() async throws {
            let host = try await CovM1Make.gallery(.assets, scenario: .balanceFailure) { $0.showTestnets = true }
            let window = await render(host, size: CGSize(width: 1500, height: 1100))
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Kusama: Network problem"))
            #expect(snapshot.button("Retry") != nil)
            #expect(snapshot.has("Westend"))
            #expect(snapshot.has("Testnet"))
            #expect(snapshot.has("Balance unavailable"))
        }

        @Test func activityShowsTheTableAndTheSelectedEntry() async throws {
            let host = try await CovM1Make.gallery(.activity, scenario: .standard)
            let window = await render(host)
            defer { window.close() }
            let snapshot = window.snapshot()
            let expected = ActivityFilter(showTestnets: false).apply(to: host.app.activity.rows(assets: host.app.portfolio.assets, chains: host.app.portfolio.chains)).count
            #expect(snapshot.has("\(expected) entries"))
            #expect(window.tableRowCounts.contains(expected))
            #expect(snapshot.nodes.contains { $0.role == "AXHeading" && $0.label == "Sent, minus 25 DOT" })
            #expect(snapshot.has("Status, Pending"))
            #expect(snapshot.has("Network, Polkadot"))
            #expect(snapshot.has("Network fee, 0.0157 DOT"))
            #expect(snapshot.nodes.contains { $0.role == "AXHeading" && $0.label == "To" })
            #expect(snapshot.button("Copy Address") != nil)
            #expect(snapshot.button("Copy Hash") != nil)
            #expect(snapshot.nodes.contains { $0.role == "AXPopUpButton" && $0.value == "Any Status" })
            // Table cells: types, assets and statuses.
            #expect(snapshot.has("Received"))
            #expect(snapshot.has("Staking reward"))
            #expect(snapshot.has("Confirmed"))
            #expect(snapshot.has("Failed"))
        }

        @Test func receiveShowsTheAddressAndTheNetworkWarning() async throws {
            let host = try await CovM1Make.gallery(.receive, scenario: .standard)
            let window = await render(host)
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.nodes.contains { $0.role == "AXHeading" && $0.label == "Receive" })
            #expect(snapshot.has("To Main Wallet"))
            #expect(snapshot.nodes.contains { $0.role == "AXPopUpButton" && $0.value == "SORA 2" })
            #expect(snapshot.has("Your SORA 2 address"))
            #expect(snapshot.has("Send only XOR on the SORA 2 network to this address."))
            #expect(snapshot.button("Copy Address") != nil)
            #expect(snapshot.button("Share") != nil)
            #expect(snapshot.button("Done") != nil)
            #expect(snapshot.button("SoraMetrics")?.help == "Show this address in the block explorer")
        }

        @Test func menuBarPanelShowsTheTotalAndQuickActions() async throws {
            let host = try await CovM1Make.gallery(.menuBarExtra, scenario: .standard)
            let window = await render(host, size: CGSize(width: 340, height: 420))
            defer { window.close() }
            let snapshot = window.snapshot()
            #expect(snapshot.has("Main Wallet"))
            #expect(snapshot.has("Unlocked"))
            #expect(snapshot.labeled("Total balance")?.value == host.app.totalValueText)
            #expect(snapshot.button("Hide balances") != nil)
            #expect(snapshot.button("Copy SORA 2 Address") != nil)
            #expect(snapshot.button("Copy Ethereum Address") != nil)
            #expect(snapshot.button("Receive…") != nil)
            #expect(snapshot.button("Open Fearless") != nil)
            #expect(snapshot.button("Lock") != nil)
            #expect(snapshot.button("Quit") != nil)
        }

        @Test func theGalleryViewPreparesItselfThenShowsTheScreen() async throws {
            let view = GalleryView(screen: .menuBarExtra, services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings(), inputs: CovM1Make.inputs)
            let window = CovM1Window(view, size: CGSize(width: 340, height: 420))
            defer { window.close() }
            #expect(await window.waitFor("Copy SORA 2 Address", timeout: 30))
            #expect(!window.contains("Preparing…"))
        }

        @Test func everyScreenDeclaresHowItIsPresented() {
            let presentations = Dictionary(grouping: GalleryScreen.allCases, by: { "\($0.presentation)" })
            #expect(presentations["mainWindow"]?.count == 16)
            #expect(presentations["sheet"]?.count == 11)
            #expect(presentations["settings"]?.count == 4)
            #expect(presentations["panel"] == [.menuBarExtra])
            #expect(GalleryScreen.portfolio.id == "portfolio")
            #expect(GalleryScreen.onboardingPhraseImport.start == .unlockedEmpty)
            #expect(GalleryScreen.lock.start == .locked)
            #expect(GalleryScreen.onboardingTouchID.start == .firstRun)
            #expect(GalleryScreen.onboardingAccountChoice.start == .unlockedEmpty)
            #expect(GalleryScreen.allCases.count == 32)
        }

        @Test func slugsAreFileNamesWithAcronymsKeptWhole() {
            #expect(GalleryScreen.portfolio.slug == "portfolio")
            #expect(GalleryScreen.sendReview.slug == "send-review")
            #expect(GalleryScreen.sendOutcomeUnknown.slug == "send-outcome-unknown")
            #expect(GalleryScreen.onboardingJSONImport.slug == "onboarding-json-import")
            #expect(GalleryScreen.onboardingTouchID.slug == "onboarding-touch-id")
            #expect(GalleryScreen.menuBarExtra.slug == "menu-bar-extra")
            let slugs = GalleryScreen.allCases.map(\.slug)
            #expect(Set(slugs).count == slugs.count, "every screen has its own file name")
            #expect(slugs.allSatisfy { $0 == $0.lowercased() && !$0.contains(" ") })
        }
    }
}
