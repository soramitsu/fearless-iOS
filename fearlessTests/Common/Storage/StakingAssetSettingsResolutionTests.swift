import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import XCTest
@testable import fearless

/// A staking choice saved for a network that is now disabled is never used, and is never overwritten by
/// setup either: it returns when its network does. Only an explicit save replaces it.
final class StakingAssetSettingsResolutionTests: XCTestCase {
    static let disabledGenesis = "7834781d38e4798d548e34ec947d19deea29df148a7bf32484b7b24dacf8d4b7"
    static let enabledGenesis = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"
    static let otherGenesis = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"
    static let parachainGenesis = "fe58ea77779b7abda7da4ec526d14db9b1e9cd40a217c34892af80a9b332b76d"

    // MARK: - Resolution

    func testSavedAssetOnADisabledNetworkFallsBackWithoutReplacingTheStoredChoice() throws {
        let disabled = try makeChain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try savedId(of: disabled),
                chains: [disabled, enabled],
                hasAccount: { _ in true }
            )
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertNil(resolution.replacement, "The saved choice must survive its network being disabled")
        XCTAssertTrue(resolution.standsInForStoredChoice)
    }

    func testSavedAssetOnAnEnabledNetworkIsKept() throws {
        let first = try makeChain(id: Self.otherGenesis, name: "Also healthy", disabled: false)
        let saved = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try savedId(of: saved),
                chains: [first, saved],
                hasAccount: { _ in true }
            )
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertNil(resolution.replacement)
    }

    func testWithoutASavedChoiceTheFirstEnabledStakingNetworkIsStored() throws {
        let disabled = try makeChain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)

        let resolution = try XCTUnwrap(
            StakingAssetSettings.resolve(saved: nil, chains: [disabled, enabled], hasAccount: { _ in true })
        )

        XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertEqual(resolution.replacement, try savedId(of: enabled))
    }

    func testOnlyDisabledStakingNetworksResolveToNothing() throws {
        let disabled = try makeChain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)

        XCTAssertNil(
            StakingAssetSettings.resolve(
                saved: try savedId(of: disabled),
                chains: [disabled],
                hasAccount: { _ in true }
            )
        )
    }

    func testSavedAssetWithoutAnAccountMissingFromStorageOrNoLongerStakingIsReplaced() throws {
        let noAccount = try makeChain(id: Self.otherGenesis, name: "No account", disabled: false)
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let gone = try makeChain(id: Self.disabledGenesis, name: "Gone", disabled: false)
        let noStaking = try makeChain(id: Self.parachainGenesis, name: "No staking", disabled: false, staking: nil)

        for saved in [try savedId(of: noAccount), try savedId(of: gone), try savedId(of: noStaking)] {
            let resolution = try XCTUnwrap(
                StakingAssetSettings.resolve(
                    saved: saved,
                    chains: [noAccount, noStaking, enabled],
                    hasAccount: { $0.chainId != Self.otherGenesis }
                )
            )

            XCTAssertEqual(resolution.chainAsset.chain.chainId, Self.enabledGenesis)
            XCTAssertEqual(resolution.replacement, try savedId(of: enabled))
        }
    }

    func testAParachainIsTheFallbackOnlyWhenNoRelayChainIsUsable() throws {
        let parachain = try makeChain(
            id: Self.parachainGenesis,
            name: "Parachain",
            disabled: false,
            parentId: Self.enabledGenesis,
            staking: "parachain"
        )
        let relay = try makeChain(id: Self.enabledGenesis, name: "Relay", disabled: false)

        let withRelay = try XCTUnwrap(
            StakingAssetSettings.resolve(saved: nil, chains: [parachain, relay], hasAccount: { _ in true })
        )
        XCTAssertEqual(withRelay.chainAsset.chain.chainId, Self.enabledGenesis)

        let withoutRelayAccount = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: nil,
                chains: [relay, parachain],
                hasAccount: { $0.chainId == Self.parachainGenesis }
            )
        )
        XCTAssertEqual(withoutRelayAccount.chainAsset.chain.chainId, Self.parachainGenesis)
        XCTAssertEqual(withoutRelayAccount.replacement, try savedId(of: parachain))
    }

    func testPoolScreenResolvesOnlyPoolNetworksAndKeepsAnyStoredChoice() throws {
        let stakingOnly = try makeChain(id: Self.otherGenesis, name: "Staking only", disabled: false)
        let pools = try makeChain(id: Self.enabledGenesis, name: "Pools", disabled: false, options: ["poolStaking"])

        let fromStakingChoice = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try savedId(of: stakingOnly),
                chains: [stakingOnly, pools],
                module: .nominationPools,
                hasAccount: { _ in true }
            )
        )
        XCTAssertEqual(fromStakingChoice.chainAsset.chain.chainId, Self.enabledGenesis)
        XCTAssertNil(fromStakingChoice.replacement, "The staking screen's choice stays stored")
        XCTAssertFalse(fromStakingChoice.standsInForStoredChoice, "Picking the shown network must not replace it")

        let withdrawnPools = try makeChain(
            id: Self.disabledGenesis, name: "Withdrawn pools", disabled: true, options: ["poolStaking"]
        )
        let fromWithdrawnPools = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: try savedId(of: withdrawnPools),
                chains: [withdrawnPools, pools],
                module: .nominationPools,
                hasAccount: { _ in true }
            )
        )
        XCTAssertTrue(fromWithdrawnPools.standsInForStoredChoice)

        let fromNothing = try XCTUnwrap(
            StakingAssetSettings.resolve(
                saved: nil,
                chains: [stakingOnly, pools],
                module: .nominationPools,
                hasAccount: { _ in true }
            )
        )
        XCTAssertEqual(fromNothing.replacement, try savedId(of: pools))

        XCTAssertNil(
            StakingAssetSettings.resolve(
                saved: nil,
                chains: [stakingOnly],
                module: .nominationPools,
                hasAccount: { _ in true }
            )
        )
    }

    // MARK: - Setup against storage

    func testSetupStoresAndPublishesTheFallbackWhenNothingIsSaved() throws {
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [enabled])
        let settings = fixture.makeSettings()

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.enabledGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: enabled))
        XCTAssertNil(settings.standIn, "The stored fallback stands in for nothing")
    }

    func testDisabledSavedNetworkKeepsTheStoredChoiceAndComesBackWhenEnabled() throws {
        let withdrawn = try makeChain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [withdrawn, enabled])
        let savedId = try savedId(of: withdrawn)
        fixture.preferences.stakingAsset = savedId
        let settings = fixture.makeSettings()

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.enabledGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, savedId)
        // Published with the asset, so a screen built from these settings knows from the start.
        let shownId = ChainAssetId(chainId: enabled.chainId, assetId: try XCTUnwrap(enabled.assets.first).id)
        XCTAssertEqual(settings.standIn, StakingAssetSettings.StandIn(shown: shownId, storedChoice: savedId))

        try fixture.store([withdrawn.replacingDisabled(false)])

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.disabledGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.disabledGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, savedId)
        XCTAssertNil(settings.standIn)
    }

    func testASetupPublishesTheNetworksItFoundUsableSoAScreenCanTellOneItHadToLeave() throws {
        let leaving = try makeChain(id: Self.disabledGenesis, name: "Leaving", disabled: false)
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [leaving, enabled])
        fixture.preferences.stakingAsset = try savedId(of: leaving)
        let settings = fixture.makeSettings()
        XCTAssertNil(settings.usableChainIds, "Nothing is published before a setup")

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.disabledGenesis))
        XCTAssertEqual(settings.usableChainIds, [Self.disabledGenesis, Self.enabledGenesis])

        // The catalog disables the network shown: the fallback's setup no longer counts it as usable.
        try fixture.store([leaving.replacingDisabled(true)])

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
        XCTAssertEqual(settings.usableChainIds, [Self.enabledGenesis])
    }

    func testAStandInIsClearedWhenNoNetworkIsLeftToShow() throws {
        let withdrawn = try makeChain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [withdrawn, enabled])
        fixture.preferences.stakingAsset = try savedId(of: withdrawn)
        let settings = fixture.makeSettings()
        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
        XCTAssertNotNil(settings.standIn)

        try fixture.store([enabled.replacingDisabled(true)])

        XCTAssertEqual(try fixture.setUp(settings), .committed(nil))
        XCTAssertNil(settings.standIn, "Nothing is shown, so nothing stands in for the stored choice")
        XCTAssertEqual(settings.usableChainIds, [])
    }

    func testNoUsableNetworkPublishesNothingAndTheChoiceReturnsWithItsNetwork() throws {
        let withdrawn = try makeChain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let fixture = try Fixture(chains: [withdrawn])
        let savedId = try savedId(of: withdrawn)
        fixture.preferences.stakingAsset = savedId
        let settings = fixture.makeSettings()

        XCTAssertEqual(try fixture.setUp(settings), .committed(nil))
        XCTAssertNil(settings.value)
        XCTAssertEqual(fixture.preferences.stakingAsset, savedId)

        try fixture.store([withdrawn.replacingDisabled(false)])

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.disabledGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.disabledGenesis)
    }

    func testExplicitSaveSupersedesASetupStillResolving() throws {
        let fallback = try makeChain(id: Self.enabledGenesis, name: "Fallback", disabled: false, addressPrefix: 0)
        let chosen = try makeChain(id: Self.otherGenesis, name: "Chosen", disabled: false, addressPrefix: 2)
        let fixture = try Fixture(chains: [fallback, chosen])
        let settings = fixture.makeSettings()
        let chosenAsset = ChainAsset(chain: chosen, asset: try XCTUnwrap(chosen.assets.first))

        fixture.queue.isSuspended = true
        let pending = fixture.startSetUp(settings)
        settings.save(value: chosenAsset)
        fixture.queue.isSuspended = false

        XCTAssertEqual(try pending.wait(), .superseded, "Only the save publishes")
        XCTAssertEqual(settings.value?.chain.chainId, Self.otherGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: chosen))

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.otherGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.otherGenesis)
    }

    func testSetupResolvesAgainWhenAnotherInstanceSavesMeanwhile() throws {
        let fallback = try makeChain(id: Self.enabledGenesis, name: "Fallback", disabled: false, addressPrefix: 0)
        let chosen = try makeChain(id: Self.otherGenesis, name: "Chosen", disabled: false, addressPrefix: 2)
        let fixture = try Fixture(chains: [fallback, chosen])
        let resolving = fixture.makeSettings()
        let elsewhere = fixture.makeSettings()

        fixture.queue.isSuspended = true
        let pending = fixture.startSetUp(resolving)
        elsewhere.save(value: ChainAsset(chain: chosen, asset: try XCTUnwrap(chosen.assets.first)))
        fixture.queue.isSuspended = false

        XCTAssertEqual(try pending.wait(), .committed(Self.otherGenesis), "The fallback it read first is obsolete")
        XCTAssertEqual(resolving.value?.chain.chainId, Self.otherGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: chosen))
    }

    func testChoosingTheDisplayedFallbackReplacesAChoiceOnADisabledNetwork() throws {
        let withdrawn = try makeChain(id: Self.disabledGenesis, name: "Withdrawn", disabled: true)
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [withdrawn, enabled])
        fixture.preferences.stakingAsset = try savedId(of: withdrawn)
        let settings = fixture.makeSettings()

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))

        // What a screen built from these settings decides when the row shown is picked: it reads the stand-in
        // the setup published, not one of its own.
        let shown = try savedId(of: enabled)
        XCTAssertTrue(
            StakingAssetSettings.isNewChoice(
                shown,
                displayed: settings.value?.chainAssetId,
                stored: fixture.preferences.stakingAsset,
                standIn: settings.standIn
            )
        )
        try fixture.save(ChainAsset(chain: enabled, asset: try XCTUnwrap(enabled.assets.first)), in: settings)
        XCTAssertNil(settings.standIn, "The saved asset is the stored choice")
        try fixture.store([withdrawn.replacingDisabled(false)])

        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: enabled))
        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
    }

    func testPoolSettingsUseAPoolNetworkAndKeepTheStakingChoice() throws {
        let stakingOnly = try makeChain(id: Self.otherGenesis, name: "Staking only", disabled: false, addressPrefix: 0)
        let pools = try makeChain(id: Self.enabledGenesis, name: "Pools", disabled: false, options: ["poolStaking"])
        let fixture = try Fixture(chains: [stakingOnly, pools])
        let stakingChoice = try savedId(of: stakingOnly)
        fixture.preferences.stakingAsset = stakingChoice
        let settings = fixture.makeSettings(module: .nominationPools)

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.enabledGenesis)
        XCTAssertEqual(fixture.preferences.stakingAsset, stakingChoice)
        XCTAssertNil(settings.standIn, "The staking choice is usable, by the staking screen")
        XCTAssertFalse(
            StakingAssetSettings.isNewChoice(
                try savedId(of: pools),
                displayed: settings.value?.chainAssetId,
                stored: fixture.preferences.stakingAsset,
                standIn: settings.standIn
            )
        )
    }

    func testSetupFallsBackToAParachainWhenNoRelayChainIsUsable() throws {
        let relay = try makeChain(id: Self.enabledGenesis, name: "Relay", disabled: true, addressPrefix: 0)
        let parachain = try makeChain(
            id: Self.parachainGenesis,
            name: "Parachain",
            disabled: false,
            addressPrefix: 1284,
            parentId: Self.enabledGenesis,
            staking: "parachain"
        )
        let fixture = try Fixture(chains: [relay, parachain])
        let settings = fixture.makeSettings()

        // Fetched from storage too: a predicate for the saved chain or relay chains never sees it.
        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.parachainGenesis))
        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: parachain))
    }

    func testAChoiceOnANetworkWithoutAUsableNodeStaysAndReturnsWhenANodeIsFixed() throws {
        // A substrate chain whose only node is not a WebSocket endpoint has no runtime: the mapper disables it.
        let nodeless = try makeChain(
            id: Self.disabledGenesis,
            name: "No usable node",
            disabled: false,
            nodeURL: "https://public.invalid/http-only"
        )
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [nodeless, enabled])
        let savedId = try savedId(of: nodeless)
        fixture.preferences.stakingAsset = savedId
        let settings = fixture.makeSettings()

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
        XCTAssertEqual(fixture.preferences.stakingAsset, savedId)

        let repaired = try makeChain(
            id: Self.disabledGenesis,
            name: "No usable node",
            disabled: false,
            nodeURL: "wss://public.invalid/repaired"
        )
        try fixture.store([repaired])

        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.disabledGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.disabledGenesis)
    }

    func testALaterSetupSupersedesAnEarlierOne() throws {
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [enabled])
        let settings = fixture.makeSettings()

        fixture.queue.isSuspended = true
        let earlier = fixture.startSetUp(settings)
        let later = fixture.startSetUp(settings)
        fixture.queue.isSuspended = false

        XCTAssertEqual(try earlier.wait(), .superseded)
        XCTAssertEqual(try later.wait(), .committed(Self.enabledGenesis))
        XCTAssertEqual(settings.value?.chain.chainId, Self.enabledGenesis)
    }

    func testAFailedReadIsReportedAndPublishesNothing() throws {
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false)
        let fixture = try Fixture(chains: [enabled])
        let settings = fixture.makeSettings()

        fixture.queue.isSuspended = true
        let pending = fixture.startSetUp(settings)
        XCTAssertTrue(fixture.waitUntil { fixture.queue.operationCount == 2 }, "The read was never queued")
        fixture.queue.cancelAllOperations()
        fixture.queue.isSuspended = false

        guard case .failed = try pending.wait() else {
            return XCTFail("A cancelled read must fail the setup")
        }
        XCTAssertNil(settings.value)
        XCTAssertNil(fixture.preferences.stakingAsset)
    }

    /// The observer saves from main too, which takes the setup-generation lock: a write held under that lock
    /// would block it as well.
    func testSavingFromTheMainQueueObserverNeverWaitsEither() throws {
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false, addressPrefix: 0)
        let other = try makeChain(id: Self.otherGenesis, name: "Other", disabled: false, addressPrefix: 2)
        let otherAsset = ChainAsset(chain: other, asset: try XCTUnwrap(other.assets.first))
        let fixture = try Fixture(chains: [enabled, other])
        fixture.preferences.stakingAsset = ChainAssetId(chainId: Self.disabledGenesis, assetId: "gone")
        let settings = fixture.makeSettings()
        var hasSaved = false
        fixture.preferences.mainQueueObserver = {
            _ = settings.value
            guard !hasSaved else { return }
            hasSaved = true
            settings.save(value: otherAsset)
        }

        // The observer's save lands while the setup commits its replacement, so the setup is superseded.
        XCTAssertEqual(try fixture.setUp(settings), .superseded)
        try fixture.save(otherAsset, in: settings)

        XCTAssertEqual(fixture.preferences.writesThatWaitedForMain, 0, "A write waited for main under a lock")
        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: other))
        XCTAssertEqual(settings.value?.chain.chainId, Self.otherGenesis)
    }

    /// A defaults write posts UserDefaults.didChangeNotification synchronously, and an observer on the main
    /// queue makes the writer wait for main. Main must never be waiting for these settings at that moment.
    func testStoringNeverWaitsForMainWhileHoldingTheSettings() throws {
        let enabled = try makeChain(id: Self.enabledGenesis, name: "Healthy", disabled: false, addressPrefix: 0)
        let other = try makeChain(id: Self.otherGenesis, name: "Other", disabled: false, addressPrefix: 2)
        let fixture = try Fixture(chains: [enabled, other])
        fixture.preferences.stakingAsset = ChainAssetId(chainId: Self.disabledGenesis, assetId: "gone")
        let settings = fixture.makeSettings()
        fixture.preferences.mainQueueObserver = { _ = settings.value }

        // The stored choice is gone, so setup stores its replacement; then an explicit save.
        XCTAssertEqual(try fixture.setUp(settings), .committed(Self.enabledGenesis))
        try fixture.save(ChainAsset(chain: other, asset: try XCTUnwrap(other.assets.first)), in: settings)

        XCTAssertEqual(fixture.preferences.observedWrites, 2)
        XCTAssertEqual(fixture.preferences.writesThatWaitedForMain, 0, "A write waited for main under a lock")
        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: other))
    }
}

/// What the asset a screen shows stands in for: published with the asset, and bound to the stored choice the
/// setup read, so a choice stored since is never overwritten.
final class StakingAssetSettingsStandInTests: XCTestCase {
    private typealias Genesis = StakingAssetSettingsResolutionTests

    func testPickingTheAssetOnScreenIsANewChoiceOnlyWhereItStandsInForTheStoredOne() throws {
        let shown = try savedId(of: makeChain(id: Genesis.enabledGenesis, name: "Shown", disabled: false))
        let withdrawn = try savedId(of: makeChain(id: Genesis.disabledGenesis, name: "Withdrawn", disabled: true))
        let otherKind = try savedId(of: makeChain(id: Genesis.otherGenesis, name: "Staking only", disabled: false))

        let isNew = { (choice: ChainAssetId, stored: ChainAssetId, standIn: StakingAssetSettings.StandIn?) in
            StakingAssetSettings.isNewChoice(choice, displayed: shown, stored: stored, standIn: standIn)
        }
        let standingIn = StakingAssetSettings.StandIn(shown: shown, storedChoice: withdrawn)

        XCTAssertTrue(isNew(shown, withdrawn, standingIn))
        // The pool screen shows a pool network while the staking screen's choice stays: tapping it changes nothing.
        XCTAssertFalse(isNew(shown, otherKind, nil))
        XCTAssertTrue(isNew(withdrawn, shown, nil))
        XCTAssertFalse(isNew(shown, shown, StakingAssetSettings.StandIn(shown: shown, storedChoice: shown)))
        // Another screen stored a choice since: the asset shown no longer stands in for what is stored.
        XCTAssertFalse(isNew(shown, otherKind, standingIn))
        XCTAssertTrue(StakingAssetSettings.isStandInOutdated(standingIn, stored: otherKind))
        XCTAssertFalse(StakingAssetSettings.isStandInOutdated(standingIn, stored: withdrawn))
        XCTAssertFalse(StakingAssetSettings.isStandInOutdated(nil, stored: otherKind))
    }

    /// Pool settings and the choice rule, as the pool screen uses them; no screen is built here.
    func testPoolSettingsStandingInDoNotLetAPickOverwriteAChoiceAnotherScreenStoredSince() throws {
        let withdrawnPools = try makeChain(
            id: Genesis.disabledGenesis, name: "Withdrawn pools", disabled: true, addressPrefix: 0, options: ["poolStaking"]
        )
        let pools = try makeChain(
            id: Genesis.enabledGenesis, name: "Pools", disabled: false, addressPrefix: 2, options: ["poolStaking"]
        )
        let stakingOnly = try makeChain(id: Genesis.otherGenesis, name: "Staking only", disabled: false, addressPrefix: 7)
        let fixture = try Fixture(chains: [withdrawnPools, pools, stakingOnly])
        fixture.preferences.stakingAsset = try savedId(of: withdrawnPools)
        let poolSettings = fixture.makeSettings(module: .nominationPools)

        XCTAssertEqual(try fixture.setUp(poolSettings), .committed(Genesis.enabledGenesis))
        let shown = try savedId(of: pools)
        XCTAssertEqual(
            poolSettings.standIn,
            StakingAssetSettings.StandIn(shown: shown, storedChoice: try savedId(of: withdrawnPools))
        )

        // The staking screen stores another choice; the pool screen, still open, shows the pool network.
        let stakingChoice = ChainAsset(chain: stakingOnly, asset: try XCTUnwrap(stakingOnly.assets.first))
        try fixture.save(stakingChoice, in: fixture.makeSettings())
        let stored = fixture.preferences.stakingAsset

        XCTAssertFalse(
            StakingAssetSettings.isNewChoice(shown, displayed: shown, stored: stored, standIn: poolSettings.standIn),
            "Picking the pool network shown must not overwrite the choice stored since"
        )
        XCTAssertTrue(StakingAssetSettings.isStandInOutdated(poolSettings.standIn, stored: stored))

        // Resolved again, the pool network stands in for nothing: the stored choice is usable, by staking.
        XCTAssertEqual(try fixture.setUp(poolSettings), .committed(Genesis.enabledGenesis))
        XCTAssertNil(poolSettings.standIn)
        XCTAssertEqual(fixture.preferences.stakingAsset, try savedId(of: stakingOnly))
    }
}

// MARK: - Helpers

/// What a setup came to, by chain, so it can be compared.
private enum Outcome: Equatable {
    case committed(ChainModel.Id?)
    case superseded
    case failed(String)

    init(_ outcome: StakingAssetSettings.SetupOutcome) {
        switch outcome {
        case let .committed(chainAsset):
            self = .committed(chainAsset?.chain.chainId)
        case .superseded:
            self = .superseded
        case let .failed(error):
            self = .failed(String(describing: error))
        }
    }
}

private final class PendingSetUp {
    let done = XCTestExpectation(description: "setup")
    var outcome: Outcome?

    func wait() throws -> Outcome {
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed)
        return try XCTUnwrap(outcome)
    }
}

private final class Fixture {
    let facade = SubstrateStorageTestFacade()
    let preferences = MainQueueObservedSettings()
    let queue = OperationQueue()
    let wallet = AccountGenerator.generateMetaAccount()

    init(chains: [ChainModel]) throws {
        try store(chains)
    }

    func store(_ chains: [ChainModel]) throws {
        let repository: CoreDataRepository<ChainModel, CDChain> = facade.createRepository(
            filter: nil,
            sortDescriptors: [],
            mapper: AnyCoreDataMapper(ChainModelMapper())
        )
        let saveOperation = repository.saveOperation({ chains }, { [] })
        OperationQueue().addOperations([saveOperation], waitUntilFinished: true)
        _ = try saveOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
    }

    func makeSettings(module: StakingAssetSettings.Module = .staking) -> StakingAssetSettings {
        StakingAssetSettings(
            storageFacade: facade,
            settings: preferences,
            operationQueue: queue,
            wallet: wallet,
            module: module
        )
    }

    func startSetUp(_ settings: StakingAssetSettings) -> PendingSetUp {
        let pending = PendingSetUp()
        settings.resolveAndCommit(runningCompletionIn: .main) { outcome in
            pending.outcome = Outcome(outcome)
            pending.done.fulfill()
        }
        return pending
    }

    func setUp(_ settings: StakingAssetSettings) throws -> Outcome {
        try startSetUp(settings).wait()
    }

    /// Spins the main run loop until `condition` holds, for at most 10 s.
    func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return true
    }

    func save(_ chainAsset: ChainAsset, in settings: StakingAssetSettings) throws {
        let done = XCTestExpectation(description: "save")
        settings.save(value: chainAsset, runningCompletionIn: .main) { _ in done.fulfill() }
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed)
    }
}

/// Stores like the app's settings and, like a defaults write, makes every write off the main thread
/// wait for `mainQueueObserver` to run on main. A write that has to wait over a second is counted:
/// main was blocked, which in the app is a deadlock.
private final class MainQueueObservedSettings: SettingsManagerProtocol {
    private let lock = NSLock()
    private var values: [String: Any] = [:]
    private var writes = 0
    private var waitedWrites = 0

    var mainQueueObserver: (() -> Void)?

    var observedWrites: Int { locked { writes } }
    var writesThatWaitedForMain: Int { locked { waitedWrites } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func store(_ value: Any?, for key: String) {
        locked { values[key] = value }

        guard let observer = mainQueueObserver, !Thread.isMainThread else {
            mainQueueObserver?()
            return
        }

        let delivered = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            observer()
            delivered.signal()
        }

        let waited = delivered.wait(timeout: .now() + 1) == .timedOut
        locked {
            writes += 1
            waitedWrites += waited ? 1 : 0
        }
    }

    func set(value: Bool, for key: String) { store(value, for: key) }
    func set(value: Int, for key: String) { store(value, for: key) }
    func set(value: Double, for key: String) { store(value, for: key) }
    func set(value: String, for key: String) { store(value, for: key) }
    func set(value: Data, for key: String) { store(value, for: key) }
    func set(anyValue: Any, for key: String) { store(anyValue, for: key) }
    func bool(for key: String) -> Bool? { locked { values[key] as? Bool } }
    func integer(for key: String) -> Int? { locked { values[key] as? Int } }
    func double(for key: String) -> Double? { locked { values[key] as? Double } }
    func string(for key: String) -> String? { locked { values[key] as? String } }
    func data(for key: String) -> Data? { locked { values[key] as? Data } }
    func anyValue(for key: String) -> Any? { locked { values[key] } }
    func removeValue(for key: String) { store(nil, for: key) }
    func removeAll() { locked { values.removeAll() } }
}

private func savedId(of chain: ChainModel) throws -> ChainAssetId {
    ChainAssetId(chainId: chain.chainId, assetId: try XCTUnwrap(chain.assets.first).id)
}

/// A catalog entry shaped like the production chain catalog, with one staking asset unless `staking`
/// is nil.
private func makeChain(
    id: String,
    name: String,
    disabled: Bool,
    addressPrefix: Int = 42,
    parentId: String? = nil,
    options: [String] = [],
    staking: String? = "relaychain",
    nodeURL: String? = nil
) throws -> ChainModel {
    let node = nodeURL ?? "wss://public.invalid/\(id.prefix(8))"
    let parent = parentId.map { "\"parentId\": \"\($0)\"," } ?? ""
    let optionList = options.map { "\"\($0)\"" }.joined(separator: ", ")
    let stakingType = staking.map { ",\n      \"staking\": \"\($0)\"" } ?? ""
    let json = """
    {
      "disabled": \(disabled),
      "chainId": "\(id)",
      \(parent)
      "name": "\(name)",
      "ecosystem": "substrate",
      "options": [\(optionList)],
      "assets": [
        {
          "id": "asset-\(id.prefix(8))",
          "name": "\(name) token",
          "symbol": "tok",
          "precision": 12,
          "priceId": "public-test-token",
          "icon": "https://public.invalid/token.svg",
          "color": "C547CB",
          "isUtility": true,
          "type": "normal"\(stakingType)
        }
      ],
      "nodes": [ { "url": "\(node)", "name": "Public test node" } ],
      "icon": "https://public.invalid/chain.svg",
      "addressPrefix": \(addressPrefix)
    }
    """
    return try JSONDecoder().decode(ChainModel.self, from: Data(json.utf8))
}

final class StakingAssetEligibilityTests: XCTestCase {
    func testLosingTheLastStakingAssetRemovesTheChainFromUsableNetworks() throws {
        let outgoing = try makeChain(id: "outgoing", name: "Outgoing", disabled: false, staking: nil)
        let eligible = try makeChain(id: "eligible", name: "Eligible", disabled: false)
        let resolution = try XCTUnwrap(StakingAssetSettings.resolve(
            saved: savedId(of: outgoing), chains: [outgoing, eligible], hasAccount: { _ in true }
        ))
        XCTAssertEqual(resolution.chainAsset.chain.chainId, eligible.chainId)
        XCTAssertEqual(resolution.usableChainIds, [eligible.chainId])
    }
}
