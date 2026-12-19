import AppKit
import DesignSystem
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

extension CovM1Tests {
    /// Models behind the M1 screens: auto-lock, settings, routes, the app
    /// model's guards and the stores' edge cases.
    @MainActor
    @Suite("App models")
    struct CovM1ModelTests {
        private final class CovM1LockCounter {
            var count = 0
        }

        // MARK: Auto-lock

        @Test func sleepLocksOnlyWhileTheControllerListens() async {
            let counter = CovM1LockCounter()
            var policy = AutoLockPolicy(idleMinutes: 5, lockOnSleep: true, lockOnScreenLock: true)
            let controller = AutoLockController(policy: { policy }, isUnlocked: { true }, lock: { counter.count += 1 })
            controller.start()
            controller.start()
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(counter.count == 1, "starting twice listens once")
            policy.lockOnSleep = false
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(counter.count == 1, "the policy is read at the moment of the event")
            controller.stop()
            policy.lockOnSleep = true
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(counter.count == 1, "a stopped controller hears nothing")
            controller.start()
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(counter.count == 2, "it can listen again")
            controller.stop()
        }

        @Test func theAppLocksWhenTheMacSleeps() async throws {
            let (clipboard, _) = CovM1Make.clipboard()
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings(), clipboard: clipboard)
            app.start()
            #expect(await waitUntil { app.route == .main && app.selectedWallet != nil })
            app.noteActivity()
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(await waitUntil { app.route == .locked })
            #expect(app.wallets.isEmpty)
        }

        @Test func theRunningTimerLocksAnIdleApp() async {
            let counter = CovM1LockCounter()
            var now = Date(timeIntervalSince1970: 50_000)
            let controller = AutoLockController(
                policy: { AutoLockPolicy(idleMinutes: 1, lockOnSleep: false, lockOnScreenLock: false) },
                isUnlocked: { true }, lock: { counter.count += 1 }, now: { now }
            )
            controller.start()
            defer { controller.stop() }
            #expect(counter.count == 0)
            // The timer looks every five seconds; by then the app has been idle for two minutes.
            now += 120
            #expect(await waitUntil { counter.count >= 1 })
        }

        @Test func anEventInTheAppRestartsTheIdleTime() throws {
            let counter = CovM1LockCounter()
            var now = Date(timeIntervalSince1970: 50_000)
            let controller = AutoLockController(
                policy: { AutoLockPolicy(idleMinutes: 1, lockOnSleep: false, lockOnScreenLock: false) },
                isUnlocked: { true }, lock: { counter.count += 1 }, now: { now }
            )
            controller.start()
            defer { controller.stop() }
            now += 45
            // A mouse button pressed in the app, addressed to no window: nothing but the monitors sees it.
            let event = try #require(NSEvent.mouseEvent(
                with: .otherMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            NSApplication.shared.sendEvent(event)
            #expect(controller.lastActivity == now)
            now += 45
            controller.tick()
            #expect(counter.count == 0, "45 seconds since the event, 90 since the start")
            now += 15
            controller.tick()
            #expect(counter.count == 1)
        }

        @Test func idleSecondsCountDownAndClampAtZero() {
            let start = Date(timeIntervalSince1970: 1_000)
            let policy = AutoLockPolicy(idleMinutes: 1, lockOnSleep: false, lockOnScreenLock: true)
            #expect(policy.secondsUntilLock(lastActivity: start, now: start.addingTimeInterval(20)) == 40)
            #expect(policy.secondsUntilLock(lastActivity: start, now: start.addingTimeInterval(500)) == 0)
            #expect(AutoLockPolicy(idleMinutes: 0, lockOnSleep: true, lockOnScreenLock: true).secondsUntilLock(lastActivity: start, now: start) == nil)
            #expect(!policy.shouldLock(on: .systemWillSleep))
            #expect(policy.shouldLock(on: .screenLocked))
        }

        // MARK: Settings

        @Test func appearanceChoicesMapToSchemesAndAppKitAppearances() {
            #expect(AppearancePreference.allCases.map(\.displayName) == ["Match System", "Light", "Dark"])
            #expect(AppearancePreference.system.colorScheme == nil)
            #expect(AppearancePreference.light.colorScheme == .light)
            #expect(AppearancePreference.dark.colorScheme == .dark)
            #expect(AppearancePreference.system.nsAppearance == nil)
            #expect(AppearancePreference.light.nsAppearance?.name == .aqua)
            #expect(AppearancePreference.dark.nsAppearance?.name == .darkAqua)
            #expect(AppearancePreference.dark.id == "dark")
        }

        @Test func everySettingPersistsAndReadsBack() {
            let suite = "fearless.covm1.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults: defaults)
            settings.fiatCode = "jpy"
            settings.appearance = .dark
            settings.hideZeroBalances = true
            settings.showTestnets = true
            settings.menuBarExtraEnabled = true
            settings.balancesHidden = true
            settings.inspectorVisible = false
            settings.autoLockMinutes = -3
            settings.lockOnSleep = false
            settings.lockOnScreenLock = false
            settings.setHidden(true, assetID: PreviewCatalog.dot.id)
            settings.setHidden(true, assetID: PreviewCatalog.ksm.id)
            settings.setHidden(false, assetID: PreviewCatalog.ksm.id)
            settings.selectedWalletID = "covm1-wallet"

            let reread = AppSettings(defaults: defaults)
            #expect(reread.fiatCode == "jpy")
            #expect(reread.fiat == FiatCurrency.named("jpy"))
            #expect(reread.appearance == .dark)
            #expect(reread.hideZeroBalances)
            #expect(reread.showTestnets)
            #expect(reread.menuBarExtraEnabled)
            #expect(reread.balancesHidden)
            #expect(!reread.inspectorVisible)
            #expect(reread.autoLockMinutes == 0, "a negative idle time is stored as never")
            #expect(!reread.lockOnSleep)
            #expect(!reread.lockOnScreenLock)
            #expect(reread.autoLockPolicy == AutoLockPolicy(idleMinutes: 0, lockOnSleep: false, lockOnScreenLock: false))
            #expect(reread.isHidden(PreviewCatalog.dot.id))
            #expect(!reread.isHidden(PreviewCatalog.ksm.id))
            #expect(reread.selectedWalletID == "covm1-wallet")

            reread.forgetWalletState()
            #expect(reread.hiddenAssetKeys.isEmpty)
            #expect(reread.selectedWalletID == nil)
            #expect(AppSettings(defaults: defaults).selectedWalletID == nil)

            reread.fiatCode = "covm1-unknown"
            #expect(reread.fiat == .usd, "an unknown code falls back to US dollars")
            #expect(AppSettings.autoLockChoices.contains(0))
        }

        // MARK: Routes

        @Test func sectionsHaveTitlesAndSymbols() {
            #expect(SidebarSection.allCases.map(\.title) == ["Portfolio", "Assets", "Activity", "Polkaswap", "Networks"])
            #expect(Set(SidebarSection.allCases.map(\.symbol)).count == 5)
            #expect(SidebarSection.networks.id == "networks")
            let toast = Toast(text: "a", symbol: "b")
            #expect(toast != Toast(text: "a", symbol: "b"), "every toast is a new one")
            #expect(toast == toast)
        }

        @Test func sheetRoutesAreIdentifiedByTheirModel() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            app.presentSend()
            guard case .send(let send) = app.sheet else { Issue.record("send"); return }
            #expect(app.sheet?.id == "send-\(send.id)")
            app.presentReceive()
            guard case .receive(let receive) = app.sheet else { Issue.record("receive"); return }
            #expect(app.sheet?.id == "receive-\(receive.id)")
            app.presentAddWallet(creating: false)
            guard case .addWallet(let add) = app.sheet else { Issue.record("add"); return }
            #expect(app.sheet?.id == "add-\(add.id)")
            app.dismissSheet()
            let wallet = try #require(app.selectedWallet)
            app.presentBackup(for: wallet)
            #expect(app.sheet?.id == "backup")
            app.dismissSheet()
            #expect(app.sheet == nil)
        }

        // MARK: App model guards

        @Test func sendAndReceiveExplainWhyTheyCannotOpen() async throws {
            let (watch, _) = try await CovM1Make.unlockedApp(wallet: PreviewSampleData.watchWalletID)
            watch.presentSend()
            #expect(watch.sheet == nil)
            #expect(watch.toast?.text == "Watch-only wallets cannot send.")

            let gate = CovM1Gate()
            let services = CovM1Make.services(catalog: { CovM1Catalog(base: $0, gate: gate) })
            let (loading, _) = try await CovM1Make.startedApp(services: services)
            loading.presentSend()
            #expect(loading.toast?.text == "Balances are still loading.")
            loading.presentReceive()
            #expect(loading.toast?.text == "Networks are still loading.")
            #expect(loading.sheet == nil)
            await gate.open()
            #expect(await waitUntil { !loading.portfolio.isRefreshing && loading.portfolio.lastUpdated != nil })
        }

        @Test func lateWalletListCannotRestoreAClearedSelection() async {
            await checkLateWalletList(failure: nil)
        }

        @Test func lateWalletErrorCannotRestoreAClearedAlert() async {
            await checkLateWalletList(failure: .storage("disk full"))
        }

        private func checkLateWalletList(failure: WalletError?) async {
            let gate = CovM1Gate()
            let services = CovM1Make.services(wallets: {
                CovM1Wallets(base: $0, failWallets: failure, walletsGate: gate)
            })
            let (clipboard, pasteboard) = CovM1Make.clipboard()
            defer { pasteboard.releaseGlobally() }
            let app = AppModel(services: services, settings: makeSettings(), clipboard: clipboard)
            let opening = Task { await app.handle(.unlocked) }
            #expect(await waitUntil { app.isUnlocked })
            await app.handle(.locked)
            await gate.open()
            await opening.value
            #expect(!app.isUnlocked)
            #expect(app.wallets.isEmpty)
            #expect(!app.walletsLoaded)
            #expect(app.selectedWalletID == nil)
            #expect(app.walletsError == nil)
        }

        @Test func slowCopyCannotOverwriteTheLatestNetworkAddress() async throws {
            let gate = CovM1Gate()
            let started = CovM1LockCounter()
            let services = CovM1Make.services(wallets: {
                CovM1Wallets(base: $0, addressGate: gate, heldAddressChain: PreviewCatalog.polkadot.id,
                             onAddressRequest: { started.count += 1 })
            })
            let (app, pasteboard) = try await CovM1Make.unlockedApp(services: services)
            defer { pasteboard.releaseGlobally() }
            let slow = Task { await app.copyAddress(on: PreviewCatalog.polkadot) }
            #expect(await waitUntil { started.count == 1 })
            await app.copyAddress(on: PreviewCatalog.ethereum)
            #expect(pasteboard.string(forType: .string) == PreviewSampleData.evmAccount0)
            await gate.open()
            await slow.value
            #expect(pasteboard.string(forType: .string) == PreviewSampleData.evmAccount0)
            #expect(app.toast?.text == "Ethereum address copied")
        }

        @Test func slowCopyIsDiscardedAfterSwitchingAwayAndBack() async throws {
            let gate = CovM1Gate()
            let started = CovM1LockCounter()
            let services = CovM1Make.services(wallets: {
                CovM1Wallets(base: $0, addressGate: gate, onAddressRequest: { started.count += 1 })
            })
            let (app, pasteboard) = try await CovM1Make.unlockedApp(services: services)
            defer { pasteboard.releaseGlobally() }
            let original = try #require(app.selectedWalletID)
            let slow = Task { await app.copyAddress(on: PreviewCatalog.polkadot) }
            #expect(await waitUntil { started.count == 1 })
            await app.selectWallet(PreviewSampleData.savingsWalletID)
            #expect(app.selectedWalletID != original)
            await app.selectWallet(original)
            await gate.open()
            await slow.value
            #expect(pasteboard.string(forType: .string) == nil)
            #expect(app.toast == nil)
        }

        @Test func explorerFailureDoesNotFollowTheUserToAnotherWallet() async throws {
            let gate = CovM1Gate()
            let started = CovM1LockCounter()
            let services = CovM1Make.services(wallets: {
                CovM1Wallets(base: $0, failAddress: .unsupportedChain, addressGate: gate,
                             onAddressRequest: { started.count += 1 })
            })
            let (app, pasteboard) = try await CovM1Make.unlockedApp(services: services)
            defer { pasteboard.releaseGlobally() }
            let slow = Task { await app.showAccountInExplorer(on: PreviewCatalog.polkadot) }
            #expect(await waitUntil { started.count == 1 })
            await app.selectWallet(PreviewSampleData.savingsWalletID)
            await gate.open()
            await slow.value
            #expect(app.toast == nil)
        }

        @Test func addressErrorsBecomeToasts() async throws {
            let services = CovM1Make.services(wallets: { CovM1Wallets(base: $0, failAddress: .unsupportedChain) })
            let (app, pasteboard) = try await CovM1Make.unlockedApp(services: services)
            await app.copyAddress()
            #expect(pasteboard.string(forType: .string) == nil)
            #expect(app.toast?.symbol == "exclamationmark.triangle")
            app.showToast("reset", symbol: "x")
            await app.showAccountInExplorer(on: PreviewCatalog.polkadot)
            #expect(app.toast?.symbol == "exclamationmark.triangle", "a failed lookup never opens a browser")
            #expect(app.toast?.text != "reset")
        }

        @Test func aDroppedBackupOpensTheJSONStep() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("covm1-\(UUID().uuidString).json")
            try Data("{}".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            app.importJSON(from: url)
            guard case .addWallet(let model) = app.sheet else {
                Issue.record("a dropped JSON file opens Add Wallet")
                return
            }
            #expect(await waitUntil { model.step == .importJSON })
            app.dismissSheet()

            app.lock()
            #expect(await waitUntil { app.route == .locked })
            app.importJSON(from: url)
            #expect(app.sheet == nil, "nothing opens while locked")
        }

        @Test func walletPositionsOutsideTheListAreIgnored() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            await app.selectWallet(at: 0)
            await app.selectWallet(at: 4)
            #expect(app.selectedWallet?.id == PreviewSampleData.mainWalletID)
            await app.selectWallet(at: 2)
            #expect(app.selectedWallet?.id == PreviewSampleData.savingsWalletID)
            await app.selectWallet(WalletID(UUID()))
            #expect(app.selectedWallet?.id == PreviewSampleData.savingsWalletID)
            #expect(app.walletsNeedingBackup == 1)
        }

        @Test func lockedAppIgnoresActions() async throws {
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.locked.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            app.start(monitorSystem: false)
            #expect(await waitUntil { app.route == .locked })
            app.presentSend()
            app.presentReceive()
            app.presentAddWallet(creating: true)
            #expect(app.sheet == nil)
            #expect(app.totalValueText == "—")
            app.lock()
            await app.copyAddress()
            await app.refresh()
            #expect(app.toast == nil)
        }

        @Test func deletingWalletsInSettingsUpdatesTheAppUntilNoneAreLeft() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            await app.walletsSettings.load()
            let main = try #require(app.wallets.first { $0.id == PreviewSampleData.mainWalletID })
            await app.walletsSettings.delete(main)
            #expect(await waitUntil { app.selectedWallet?.id == PreviewSampleData.savingsWalletID })
            #expect(await waitUntil { app.portfolio.walletID == PreviewSampleData.savingsWalletID && !app.portfolio.isRefreshing })
            for wallet in app.wallets {
                await app.walletsSettings.delete(wallet)
            }
            #expect(await waitUntil { app.route == .onboarding && app.onboarding?.mode == .firstWallet })
            #expect(app.wallets.isEmpty)
        }

        // MARK: Stores

        @Test func anAssetWithoutAnAnswerIsReportedAsFailed() async throws {
            let services = CovM1Make.services(balances: { CovM1Balances(base: $0, droppedAssets: [PreviewCatalog.dotAssetHub.id]) })
            let wallet = try #require(try await services.wallets.wallets().first)
            let store = PortfolioStore(services: services)
            await store.refresh(wallet: wallet, fiat: .usd, includeTestnets: false)
            #expect(store.balances[PreviewCatalog.dotAssetHub.id] == .failed("No answer for this asset."))
            #expect(store.chainSync[PreviewCatalog.polkadotAssetHub.id] == .failed("No answer for this asset."))
            #expect(store.balances[PreviewCatalog.dotAssetHub.id]?.errorMessage == "No answer for this asset.")
            #expect(store.balances[PreviewCatalog.dot.id]?.errorMessage == nil)
            #expect(store.chain(PreviewCatalog.kusama.id)?.name == "Kusama")
            #expect(store.asset(PreviewCatalog.ksm.id)?.symbol == "KSM")
        }

        @Test func assetRowsSortAndRoundByKind() async throws {
            let fixture = try await Fixture.make()
            let usdt = try fixture.row(PreviewCatalog.usdtAssetHub)
            let dot = try fixture.row(PreviewCatalog.dot)
            #expect(usdt.displayDigits == (2, 2))
            #expect(dot.displayDigits == (0, 4))
            #expect(dot.sortSymbol == "dot polkadot")
            #expect(dot.sortNetwork == "polkadot dot")
            #expect(dot.sortPrice > 0)
            #expect(dot.sortChange > 0)
            #expect(dot.sortBalance == Decimal(string: "1250.5"))
            #expect(dot.sortValue == dot.fiatValue)
            #expect(dot.transferable == amount("750.5", 10))
            #expect(dot.locked == amount("500", 10))
            var bare = dot
            bare.balance = .loading
            bare.price = nil
            #expect(bare.sortPrice == -1)
            #expect(bare.sortChange == -1_000_000)
            #expect(bare.sortBalance == -1)
            #expect(bare.sortValue == -1)
            #expect(!bare.hasBalance)
            #expect(bare.matches("  "))
            #expect(bare.matches("polk"))
            #expect(!bare.matches("ether"))
        }

        @Test func activityRowsNameEveryDirectionAndStatus() async throws {
            let (app, _) = try await CovM1Make.unlockedApp()
            let rows = app.activity.rows(assets: app.portfolio.assets, chains: app.portfolio.chains)
            let names = Set(rows.map(\.typeName))
            #expect(names.isSuperset(of: ["Sent", "Received", "To Self", "Staking reward"]))
            #expect(Set(rows.map(\.typeSymbol)).count == 4)
            #expect(Set(rows.map(\.statusName)) == ["Pending", "Confirmed", "Failed"])
            let other = try #require(rows.first { $0.item.direction == .other })
            let untitled = ActivityRow(
                item: ActivityItem(id: "covm1-other", walletID: other.item.walletID, assetID: other.item.assetID, direction: .other, counterparty: nil,
                                   amount: other.item.amount, fee: nil, timestamp: other.item.timestamp, status: .success, hash: nil, explorerURL: nil, title: nil),
                asset: nil, chain: nil
            )
            #expect(untitled.typeName == "Other")
            #expect(untitled.symbol == "?")
            #expect(untitled.sortAsset == "? ")
            #expect(untitled.sortCounterparty.isEmpty)
            #expect(!untitled.matches("polkadot"))
            #expect(untitled.matches("other"))
            #expect(ActivityFilter(kind: .other).apply(to: rows).allSatisfy { $0.item.direction == .other || $0.item.direction == .selfTransfer })
            #expect(ActivityFilter(kind: .received, status: .success, showTestnets: true).apply(to: rows).allSatisfy { $0.item.direction == .incoming && $0.item.status == .success })
        }

        @Test func aStaleActivityAnswerIsDropped() async throws {
            let gate = CovM1Gate()
            let services = CovM1Make.services(activity: { CovM1Activity(base: $0, gate: gate) })
            let wallet = try #require(try await services.wallets.wallets().first)
            let store = ActivityStore(services: services)
            let pending = Task { await store.refresh(wallet: wallet) }
            #expect(await waitUntil { store.state == .loading })
            store.reset()
            await gate.open()
            await pending.value
            #expect(store.state == .idle, "an answer that arrives after a reset is ignored")
            #expect(store.items.isEmpty)
        }

        // MARK: Scenes

        @Test func scenesBuildOverTheGivenModel() async throws {
            let app = AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            let scenes = FearlessScenes(model: app)
            let description = String(describing: type(of: scenes.body))
            #expect(description.contains("Window"))
            #expect(description.contains("MenuBarExtra"))
            #expect(FearlessScenes.mainWindowID == "main")
            #expect(FearlessScenes.acknowledgementsWindowID == "acknowledgements")
            let fromServices = FearlessScenes(services: app.services)
            #expect(String(describing: type(of: fromServices.body)) == description)
        }

        @Test func theScenesModelIsBuiltOnceOnFirstUse() {
            var builds = 0
            let store = SceneModelStore {
                builds += 1
                return AppModel(services: PreviewWalletServices.make(scenario: PreviewScenario.standard.instant()), settings: makeSettings(), clipboard: CovM1Make.clipboard().0)
            }
            #expect(builds == 0, "creating the scenes builds nothing")
            let first = store.model
            #expect(builds == 1)
            #expect(store.model === first, "every scene shares the one model")
            #expect(builds == 1)
        }
    }
}
