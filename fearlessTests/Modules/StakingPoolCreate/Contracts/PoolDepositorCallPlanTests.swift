import BigInt
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class PoolDepositorCallPlanTests: XCTestCase {
    func testDifferentRootIsAssignedOnlyAfterMetadataInAnAtomicBatch() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let data = fixture.data()
        let plan = try XCTUnwrap(data.callPlan)
        let builder = try fixture.capture(plan.builder(using: fixture.factory))
        XCTAssertEqual(builder.atomic, [true])
        XCTAssertEqual(builder.calls, ["create", "set_metadata", "update_roles"])
        let create = try JSONDecoder().decode(CreatePoolCall.self, from: builder.arguments[0])
        XCTAssertEqual(create.amount, 1000)
        guard case let .accoundId(root) = create.root,
              case let .accoundId(nominator) = create.nominator else { return XCTFail("Expected account IDs") }
        XCTAssertEqual(root, data.depositor.substrateAccountId)
        XCTAssertEqual(nominator, data.nominator.substrateAccountId)
        switch create.stateToggler {
        case let .bouncer(value), let .stateToggler(value):
            guard case let .accoundId(bouncer) = value else { return XCTFail("Expected bouncer account") }
            XCTAssertEqual(bouncer, data.bouncer.substrateAccountId)
        }
        let metadata = try JSONDecoder().decode(SetMetadataCall.self, from: builder.arguments[1])
        XCTAssertEqual(metadata.poolId, "18")
        XCTAssertEqual(metadata.metadata, Data("Four roles".utf8))
        let roles = try XCTUnwrap(JSONSerialization.jsonObject(with: builder.arguments[2]) as? [String: Any])
        XCTAssertEqual(roles["poolId"] as? String, "18")
        XCTAssertEqual(
            roles["newRoot"] as? [String],
            try ["Set", XCTUnwrap(data.root.substrateAccountId).base64EncodedString()]
        )
        XCTAssertEqual(
            roles["newNominator"] as? [String],
            try ["Set", XCTUnwrap(data.nominator.substrateAccountId).base64EncodedString()]
        )
        XCTAssertEqual(
            roles["newBouncer"] as? [String],
            try ["Set", XCTUnwrap(data.bouncer.substrateAccountId).base64EncodedString()]
        )
    }

    func testRootEqualToDepositorKeepsTheTwoCallTransaction() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let data = fixture.data(root: fixture.depositor)
        let builder = try fixture.capture(XCTUnwrap(data.callPlan).builder(using: fixture.factory))
        XCTAssertEqual(builder.atomic, [true])
        XCTAssertEqual(builder.calls, ["create", "set_metadata"])
    }

    func testDifferentWalletIdentityForTheSameRootAccountDoesNotAddARoleTransfer() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let alias = PoolCreateContractFixture.wallet("same-account-alias", byte: 11)
        XCTAssertNotEqual(alias.metaId, fixture.depositor.metaId)
        let builder = try fixture
            .capture(XCTUnwrap(fixture.data(root: alias).callPlan).builder(using: fixture.factory))
        XCTAssertEqual(builder.calls, ["create", "set_metadata"])
    }

    func testMetadataFailureStopsBeforeTheRoleTransfer() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let builder = PoolDepositorBuilder()
        builder.failOnCall = 1
        XCTAssertThrowsError(try XCTUnwrap(fixture.data().callPlan).builder(using: fixture.factory)(builder))
        XCTAssertEqual(builder.calls, ["create"])
        XCTAssertEqual(builder.atomic, [true])
    }

    func testRoleTransferFailureIsPropagatedWithoutReturningAnIncompletePlan() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let builder = PoolDepositorBuilder()
        builder.failOnCall = 2
        XCTAssertThrowsError(try XCTUnwrap(fixture.data().callPlan).builder(using: fixture.factory)(builder))
        XCTAssertEqual(builder.calls, ["create", "set_metadata"])
        XCTAssertEqual(builder.atomic, [true])
    }

    func testInvalidNameAndMissingRoleDoNotProduceACallPlan() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        var roles = try XCTUnwrap(fixture.data().roles)
        XCTAssertNil(StakingPoolCreateCallPlan(amount: 1000, poolId: 18, poolName: "☃", roles: roles))
        roles.root = nil
        XCTAssertNil(StakingPoolCreateCallPlan(amount: 1000, poolId: 18, poolName: "Pool", roles: roles))
        roles.root = fixture.root.substrateAccountId
        XCTAssertNotNil(StakingPoolCreateCallPlan(amount: 1000, poolId: 18, poolName: "Pool", roles: roles))
    }

    func testFeeIdentityChangesWithEachEncodedRoleAmountNameAndPoolId() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let roles = try XCTUnwrap(fixture.data().roles)
        let baseline =
            try XCTUnwrap(StakingPoolCreateCallPlan(amount: 1000, poolId: 18, poolName: "Pool", roles: roles))
        var identities = Set([baseline.feeReuseIdentifier])
        for index in 0 ..< 4 {
            var different = roles
            let account = Data(repeating: 99, count: 32)
            switch index {
            case 0: different = StakingPoolRoles(
                    depositor: account,
                    root: roles.root,
                    nominator: roles.nominator,
                    bouncer: roles.bouncer
                )
            case 1: different.root = account
            case 2: different.nominator = account
            default: different.bouncer = account
            }
            try identities
                .insert(XCTUnwrap(StakingPoolCreateCallPlan(
                    amount: 1000,
                    poolId: 18,
                    poolName: "Pool",
                    roles: different
                )).feeReuseIdentifier)
        }
        for (
            amount,
            poolId,
            name
        ) in [(BigUInt(1001), UInt32(18), "Pool"), (1000, 19, "Pool"), (1000, 18, "Pool2")] {
                try identities
                    .insert(XCTUnwrap(StakingPoolCreateCallPlan(
                        amount: amount,
                        poolId: poolId,
                        poolName: name,
                        roles: roles
                    )).feeReuseIdentifier)
            }
            XCTAssertEqual(identities.count, 8)
    }

    func testSetupAndConfirmationEstimateTheExactSameEncodedTransaction() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let data = fixture.data()
        let setup = try fixture.setup()
        setup.estimateFee(amount: 1000, poolName: data.poolName, poolId: 17, roles: data.roles)
        let first = try XCTUnwrap(fixture.proxy.requests.last)
        let confirm = fixture.confirm(data)
        confirm.estimateFee()
        let second = try XCTUnwrap(fixture.proxy.requests.last)
        XCTAssertEqual(first.0, second.0)
        let setupBuilder = try fixture.capture(first.1)
        let confirmBuilder = try fixture.capture(second.1)
        XCTAssertEqual(setupBuilder.calls, ["create", "set_metadata", "update_roles"])
        XCTAssertEqual(setupBuilder.arguments, confirmBuilder.arguments)
        XCTAssertEqual(setupBuilder.atomic, confirmBuilder.atomic)
    }

    func testOldRoleFeeCannotOverwriteTheCurrentRoleEstimate() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let setup = try fixture.setup()
        setup.estimateFee(
            amount: 1000,
            poolName: "Pool",
            poolId: 17,
            roles: fixture.data(root: fixture.depositor).roles
        )
        setup.estimateFee(amount: 1000, poolName: "Pool", poolId: 17, roles: fixture.data().roles)
        XCTAssertEqual(fixture.proxy.requests.count, 2)
        fixture.proxy.deliver(1, .success(RuntimeDispatchInfo(feeValue: 200)))
        fixture.proxy.deliver(0, .success(RuntimeDispatchInfo(feeValue: 100)))
        XCTAssertEqual(fixture.output.fees.count, 1)
        XCTAssertEqual(try fixture.output.fees[0].get().fee, "200")
    }

    func testInvalidRoleRequestInvalidatesAnOlderPendingFeeAndCanRecover() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let setup = try fixture.setup()
        setup.estimateFee(amount: 1000, poolName: "Pool", poolId: 17, roles: fixture.data().roles)
        setup.estimateFee(amount: 1000, poolName: "Pool", poolId: 17, roles: nil)
        fixture.proxy.deliver(0, .success(RuntimeDispatchInfo(feeValue: 100)))
        XCTAssertTrue(fixture.output.fees.isEmpty)
        setup.estimateFee(amount: 1000, poolName: "Pool", poolId: 17, roles: fixture.data().roles)
        fixture.proxy.deliver(1, .success(RuntimeDispatchInfo(feeValue: 200)))
        XCTAssertEqual(fixture.output.fees.count, 1)
    }

    func testSetupRejectsAPlanThatWouldChangeTheFundingAccount() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let setup = try fixture.setup()
        let data = fixture.data()
        let roles = try StakingPoolRoles(
            depositor: XCTUnwrap(data.root.substrateAccountId),
            root: data.root.substrateAccountId,
            nominator: data.nominator.substrateAccountId,
            bouncer: data.bouncer.substrateAccountId
        )
        setup.estimateFee(amount: 1000, poolName: data.poolName, poolId: 17, roles: roles)
        XCTAssertTrue(fixture.proxy.requests.isEmpty)
        setup.estimateFee(amount: 1000, poolName: data.poolName, poolId: 17, roles: data.roles)
        XCTAssertEqual(fixture.proxy.requests.count, 1)
    }

    func testConfirmationSubscribesToTheDepositorAndSubmitsWithTheInjectedFundingSigner() throws {
        let fixture = try PoolDepositorFixture()
        defer { fixture.drain() }
        let interactor = fixture.confirm()
        let request = try XCTUnwrap(fixture.subscriptions.requests.first { $0.kind == "PoolMember" })
        XCTAssertEqual(request.account, fixture.depositor.substrateAccountId)
        XCTAssertNotEqual(request.account, fixture.root.substrateAccountId)
        interactor.submit()
        let submission = try XCTUnwrap(fixture.service.requests.last)
        XCTAssertTrue((submission.signer as? PoolDepositorSigner) === fixture.signer)
        XCTAssertEqual(try fixture.capture(submission.builder).calls, ["create", "set_metadata", "update_roles"])
        submission.completion(.failure(URLError(.notConnectedToInternet)))
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.submissions.last).get())
        interactor.submit()
        try XCTUnwrap(fixture.service.requests.last).completion(.success("recovered-hash"))
        XCTAssertEqual(try XCTUnwrap(fixture.output.submissions.last).get(), "recovered-hash")
    }
}
