import BigInt
import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class SubstrateCallFactoryTests: XCTestCase {
    private let factory = SubstrateCallFactoryDefault(runtimeService: DummyRuntimeProvider())
    private let account = Data(repeating: 7, count: 32)
    private let otherAccount = Data(repeating: 9, count: 32)
    private let largeAmount = (BigUInt(1) << 128) - 1

    func testStakingAmountsPreserveFullPrecisionAndZero() throws {
        for amount in [BigUInt.zero, largeAmount] {
            XCTAssertEqual(
                try arguments(factory.bondExtra(amount: amount), "Staking", "bond_extra")["max_additional"] as? String,
                String(amount)
            )
            XCTAssertEqual(
                try arguments(factory.unbond(amount: amount), "Staking", "unbond")["value"] as? String,
                String(amount)
            )
            XCTAssertEqual(
                try arguments(factory.rebond(amount: amount), "Staking", "rebond")["value"] as? String,
                String(amount)
            )
        }
    }

    func testTransferAndReefDestinationEncodingsPreserveRecipient() throws {
        let normal = try XCTUnwrap(factory.transfer(to: account, amount: largeAmount) as? RuntimeCall<TransferCall>)
        XCTAssertEqual(normal.args.value, largeAmount)
        if case let .accoundId(value) = normal.args.dest {
            XCTAssertEqual(value, account)
        } else {
            XCTFail("Expected account-id destination")
        }
        let fallback = try arguments(factory.defaultTransfer(to: account, amount: largeAmount), "Balances", "transfer")
        XCTAssertEqual(fallback["value"] as? String, String(largeAmount))
        let reef = try XCTUnwrap(factory.reefTransfer(to: account, amount: 1) as? RuntimeCall<TransferCall>)
        if case let .indexedString(value) = reef.args.dest {
            XCTAssertEqual(value, account)
        } else {
            XCTFail("Expected Reef indexed destination")
        }
    }

    func testPayoutPreservesValidatorAndMaximumEra() throws {
        let call = try XCTUnwrap(factory.payout(validatorId: account, era: .max) as? RuntimeCall<PayoutCall>)
        XCTAssertEqual(call.args.validatorStash, account)
        XCTAssertEqual(call.args.era, UInt32.max)
        _ = try arguments(call, "Staking", "payout_stakers")
    }

    func testWithdrawUnbondedPreservesZeroAndMaximumSlashingSpans() throws {
        for count in [UInt32.zero, .max] {
            let args = try arguments(factory.withdrawUnbonded(for: count), "Staking", "withdraw_unbonded")
            XCTAssertEqual(args["num_slashing_spans"] as? String, String(count))
        }
    }

    func testArgumentlessActionsUseCorrectModulesAndEmptyArguments() throws {
        let cases: [(call: any RuntimeCallable, path: (String, String))] = [
            (factory.chill(), ("Staking", "chill")),
            (factory.cancelCandidateBondLess(), ("ParachainStaking", "cancel_candidate_bond_less")),
            (factory.cancelLeaveDelegators(), ("ParachainStaking", "cancel_leave_delegators")),
            (factory.claimPoolRewards(), ("NominationPools", "claim_payout"))
        ]
        for entry in cases {
            XCTAssertTrue(try arguments(entry.call, entry.path.0, entry.path.1).isEmpty)
        }
    }

    func testCrowdloanContributeRetainsAmountAndOptionalSignatureAbsence() throws {
        let args = try arguments(factory.contribute(to: .max, amount: largeAmount), "Crowdloan", "contribute")
        XCTAssertEqual(args["index"] as? String, String(UInt32.max))
        XCTAssertEqual(args["value"] as? String, String(largeAmount))
        XCTAssertTrue(args["signature"] is NSNull)
    }

    func testMemoAndRemarkPreserveEmptyAndBinaryPayloads() throws {
        for bytes in [Data(), Data([0, 255, 42])] {
            let memo = try XCTUnwrap(factory.addMemo(to: 7, memo: bytes) as? RuntimeCall<CrowdloanAddMemo>)
            XCTAssertEqual(memo.args.memo, bytes)
            _ = try arguments(memo, "Crowdloan", "add_memo")
            let remark = try XCTUnwrap(factory.addRemark(bytes) as? RuntimeCall<AddRemarkCall>)
            XCTAssertEqual(remark.args.remark, bytes)
            _ = try arguments(remark, "System", "remark")
        }
    }

    func testDelegationPreservesBothIndependentCountsAndAmount() throws {
        let call = try XCTUnwrap(factory.delegate(
            candidate: account,
            amount: largeAmount,
            candidateDelegationCount: 7,
            delegationCount: 13
        ) as? RuntimeCall<DelegateCall>)
        XCTAssertEqual(call.args.candidate, account)
        XCTAssertEqual(call.args.amount, largeAmount)
        XCTAssertEqual(call.args.candidateDelegationCount, 7)
        XCTAssertEqual(call.args.delegationCount, 13)
        XCTAssertEqual(call.moduleName, "ParachainStaking")
    }

    func testDelegatorBondChangesPreserveCandidateAndAmount() throws {
        let more = try XCTUnwrap(factory
            .delegatorBondMore(candidate: account, amount: largeAmount) as? RuntimeCall<DelegatorBondMoreCall>)
        XCTAssertEqual(more.args.candidate, account)
        XCTAssertEqual(more.args.more, largeAmount)
        _ = try arguments(more, "ParachainStaking", "delegator_bond_more")
        let less = try XCTUnwrap(factory.scheduleDelegatorBondLess(
            candidate: account,
            amount: largeAmount
        ) as? RuntimeCall<ScheduleDelegatorBondLessCall>)
        XCTAssertEqual(less.args.candidate, account)
        XCTAssertEqual(less.args.less, largeAmount)
        _ = try arguments(less, "ParachainStaking", "schedule_delegator_bond_less")
    }

    func testDelegationRequestDoesNotSwapDelegatorAndCollator() throws {
        let call = try XCTUnwrap(factory.executeDelegationRequest(
            delegator: account,
            collator: otherAccount
        ) as? RuntimeCall<ExecuteDelegationRequestCall>)
        XCTAssertEqual(call.args.delegator, account)
        XCTAssertEqual(call.args.candidate, otherAccount)
        _ = try arguments(call, "ParachainStaking", "execute_delegation_request")
        let revoke = try XCTUnwrap(factory
            .scheduleRevokeDelegation(candidate: account) as? RuntimeCall<ScheduleRevokeDelegationCall>)
        XCTAssertEqual(revoke.args.collator, account)
        _ = try arguments(revoke, "ParachainStaking", "schedule_revoke_delegation")
        let cancel = try XCTUnwrap(factory
            .cancelDelegationRequest(candidate: account) as? RuntimeCall<CancelDelegationRequestCall>)
        XCTAssertEqual(cancel.args.candidate, account)
        _ = try arguments(cancel, "ParachainStaking", "cancel_delegation_request")
    }

    func testCandidateBondChangesRetainAmountAndDistinctMethod() throws {
        XCTAssertEqual(
            try arguments(
                factory.candidateBondMore(amount: largeAmount),
                "ParachainStaking",
                "candidate_bond_more"
            )["more"] as? String,
            String(largeAmount)
        )
        XCTAssertEqual(
            try arguments(
                factory.scheduleCandidateBondLess(amount: largeAmount),
                "ParachainStaking",
                "schedule_candidate_bond_less"
            )["less"] as? String,
            String(largeAmount)
        )
    }

    func testJoinPoolAndMetadataKeepPoolIdentifier() throws {
        let joined = try arguments(
            factory.joinPool(poolId: "4294967295", amount: largeAmount),
            "NominationPools",
            "join"
        )
        XCTAssertEqual(joined["poolId"] as? String, "4294967295")
        XCTAssertEqual(joined["amount"] as? String, String(largeAmount))
        let call = try XCTUnwrap(factory.setPoolMetadata(poolId: "123", metadata: Data([
            0,
            255
        ])) as? RuntimeCall<SetMetadataCall>)
        XCTAssertEqual(call.args.poolId, "123")
        XCTAssertEqual(call.args.metadata, Data([0, 255]))
        _ = try arguments(call, "NominationPools", "set_metadata")
    }

    func testPoolBondMoreUsesFreeBalanceAndExactAmount() throws {
        let args = try arguments(factory.poolBondMore(amount: largeAmount), "NominationPools", "bond_extra")
        XCTAssertEqual(args["extra"] as? [String], ["FreeBalance", String(largeAmount)])
    }

    func testPoolUnbondSupportsBothRuntimeDestinationVersions() throws {
        let current = try XCTUnwrap(factory
            .poolUnbond(accountId: account, amount: largeAmount) as? RuntimeCall<PoolUnbondCall>)
        if case let .accoundId(value) = current.args.memberAccount {
            XCTAssertEqual(value, account)
        } else {
            XCTFail("Expected MultiAddress")
        }
        XCTAssertEqual(current.args.unbondingPoints, largeAmount)
        let legacy = try XCTUnwrap(factory
            .poolUnbondOld(accountId: account, amount: largeAmount) as? RuntimeCall<PoolUnbondCallOld>)
        XCTAssertEqual(legacy.args.memberAccount, account)
        XCTAssertEqual(legacy.args.unbondingPoints, largeAmount)
        _ = try arguments(current, "NominationPools", "unbond")
        _ = try arguments(legacy, "NominationPools", "unbond")
    }

    func testPoolWithdrawRetainsMemberAndSlashingSpans() throws {
        let call = try XCTUnwrap(factory.poolWithdrawUnbonded(
            accountId: account,
            numSlashingSpans: .max
        ) as? RuntimeCall<PoolWithdrawUnbondedCall>)
        if case let .accoundId(value) = call.args.memberAccount {
            XCTAssertEqual(value, account)
        } else {
            XCTFail("Expected MultiAddress")
        }
        XCTAssertEqual(call.args.numSlashingSpans, UInt32.max)
        _ = try arguments(call, "NominationPools", "withdraw_unbonded")
    }

    func testRoleUpdatesDistinguishSettingAndRemovingEachRole() throws {
        for mask in 0 ..< 8 {
            let roles = StakingPoolRoles(
                depositor: account,
                root: mask & 1 != 0 ? account : nil,
                nominator: mask & 2 != 0 ? otherAccount : nil,
                bouncer: mask & 4 != 0 ? account : nil
            )
            let args = try arguments(
                factory.nominationPoolUpdateRoles(poolId: "7", roles: roles),
                "NominationPools",
                "update_roles"
            )
            XCTAssertEqual(args["poolId"] as? String, "7")
            for (key, bit) in [("newRoot", 1), ("newNominator", 2), ("newBouncer", 4)] {
                let value = try XCTUnwrap(args[key] as? [Any])
                XCTAssertEqual(value.first as? String, mask & bit != 0 ? "Set" : "Remove")
                XCTAssertEqual(value.count, mask & bit != 0 ? 2 : 1)
            }
        }
    }

    func testMetadataDependentCallsFailWhenRuntimeUnavailable() throws {
        XCTAssertThrowsError(try factory.vestingClaim()) { XCTAssertTrue($0 is SubstrateCallFactoryError) }
        XCTAssertThrowsError(try factory.createPool(
            amount: 1,
            root: .accoundId(account),
            nominator: .accoundId(account),
            bouncer: .accoundId(account)
        )) {
            guard case SubstrateCallFactoryError.metadataUnavailable = $0 else { return XCTFail("Wrong error: \($0)") }
        }
    }
}

extension SubstrateCallFactoryTests {
    func testSwapKeepsAssetOrderAmountsAndValidFilter() throws {
        for filter in 0 ... 2 {
            let call = try XCTUnwrap(factory.swap(
                dexId: "7",
                from: "0x00",
                to: "0x01",
                amountCall: [.desiredInput: SwapAmount(type: .desiredInput, desired: largeAmount, slip: 42)],
                type: [["XYKPool"]],
                filter: filter
            ) as? RuntimeCall<SwapCall>)
            XCTAssertEqual(call.args.dexId, "7")
            XCTAssertEqual(call.args.inputAssetId.value, "0x00")
            XCTAssertEqual(call.args.outputAssetId.value, "0x01")
            XCTAssertEqual(call.args.amount[.desiredInput]?.desired, largeAmount)
            XCTAssertEqual(call.args.amount[.desiredInput]?.slip, 42)
            XCTAssertEqual(call.args.filterMode.value, UInt(filter))
            _ = try arguments(call, "LiquidityProxy", "swap")
        }
    }

    func testUnknownSwapFilterNormalizesNameAndValueTogether() throws {
        for filter in [Int.min, -1, 3, 999, Int.max] {
            let call = try XCTUnwrap(factory.swap(
                dexId: "0",
                from: "0x00",
                to: "0x01",
                amountCall: [:],
                type: [],
                filter: filter
            ) as? RuntimeCall<SwapCall>)
            XCTAssertEqual(call.args.filterMode.name, "Disabled")
            XCTAssertEqual(call.args.filterMode.value, 0)
        }
    }

    func testSwapAmountRoundTripsBothDirectionsWithoutSwappingLimits() throws {
        for direction in [SwapVariant.desiredInput, .desiredOutput] {
            let original = SwapAmount(type: direction, desired: largeAmount, slip: 42)
            let decoded = try JSONDecoder().decode(SwapAmount.self, from: JSONEncoder().encode(original))
            XCTAssertEqual(decoded.type, direction)
            XCTAssertEqual(decoded.desired, largeAmount)
            XCTAssertEqual(decoded.slip, 42)
        }
    }

    func testMalformedSwapQuantitiesFailInsteadOfBecomingZero() throws {
        for field in ["desiredAmountIn", "minAmountOut", "desiredAmountOut", "maxAmountIn"] {
            let input = field == "desiredAmountIn" || field == "minAmountOut"
            for invalid in ["-1", "+1", "1.5", "", "not-a-number", " 1", "1 ", "1e2", "0x10", "１"] {
                var values = input ? ["desiredAmountIn": "1", "minAmountOut": "2"] : [
                    "desiredAmountOut": "1",
                    "maxAmountIn": "2"
                ]
                values[field] = invalid
                XCTAssertThrowsError(
                    try JSONDecoder().decode(SwapAmount.self, from: JSONSerialization.data(withJSONObject: values)),
                    "field=\(field) invalid=\(invalid)"
                )
            }
        }
    }
}

private extension SubstrateCallFactoryTests {
    func arguments(
        _ call: any RuntimeCallable,
        _ module: String,
        _ name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [String: Any] {
        let encoded = try JSONEncoder().encode(call)
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [Any], file: file, line: line)
        XCTAssertEqual(outer.first as? String, module, file: file, line: line)
        let inner = try XCTUnwrap(outer.last as? [Any], file: file, line: line)
        XCTAssertEqual(inner.first as? String, name, file: file, line: line)
        return try XCTUnwrap(inner.last as? [String: Any], file: file, line: line)
    }
}
