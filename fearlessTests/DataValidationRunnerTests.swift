import XCTest
@testable import fearless

final class DataValidationRunnerTests: XCTestCase {
    func testEmptyValidatorsCompleteImmediately() {
        var completions = 0

        DataValidationRunner(validators: []).runValidation { completions += 1 }

        XCTAssertEqual(completions, 1)
    }

    func testSuccessfulValidatorsRunInOrderBeforeCompletion() {
        var events: [String] = []
        let runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: { XCTFail("Unexpected error") }, preservesCondition: {
                events.append("balance")
                return true
            }),
            WarningConditionViolation(onWarning: { _ in XCTFail("Unexpected warning") }, preservesCondition: {
                events.append("recipient")
                return true
            }),
            SucceedDataValidating()
        ])

        runner.runValidation { events.append("complete") }

        XCTAssertEqual(events, ["balance", "recipient", "complete"])
    }

    func testErrorStopsLaterValidatorsAndCompletion() {
        var events: [String] = []
        let runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: { events.append("error") }, preservesCondition: { false }),
            ErrorConditionViolation(onError: { XCTFail("Unexpected error") }, preservesCondition: {
                events.append("later")
                return true
            })
        ])

        runner.runValidation { events.append("complete") }

        XCTAssertEqual(events, ["error"])
    }

    func testWarningPausesUntilAcknowledgedThenResumesWithoutRepeatingEarlierChecks() throws {
        var events: [String] = []
        var warningDelegate: DataValidatingDelegate?
        let runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: { XCTFail("Unexpected error") }, preservesCondition: {
                events.append("balance")
                return true
            }),
            WarningConditionViolation(onWarning: {
                events.append("warning")
                warningDelegate = $0
            }, preservesCondition: { false }),
            ErrorConditionViolation(onError: { XCTFail("Unexpected error") }, preservesCondition: {
                events.append("recipient")
                return true
            })
        ])

        runner.runValidation { events.append("complete") }
        XCTAssertEqual(events, ["balance", "warning"])

        try XCTUnwrap(warningDelegate).didCompleteWarningHandling()

        XCTAssertEqual(events, ["balance", "warning", "recipient", "complete"])
    }

    func testEachConsecutiveWarningRequiresAcknowledgement() throws {
        var delegates: [DataValidatingDelegate] = []
        var completions = 0
        let runner = DataValidationRunner(validators: [
            WarningConditionViolation(onWarning: { delegates.append($0) }, preservesCondition: { false }),
            WarningConditionViolation(onWarning: { delegates.append($0) }, preservesCondition: { false })
        ])

        runner.runValidation { completions += 1 }
        XCTAssertEqual(delegates.count, 1)
        XCTAssertEqual(completions, 0)

        try XCTUnwrap(delegates.first).didCompleteWarningHandling()
        XCTAssertEqual(delegates.count, 2)
        XCTAssertEqual(completions, 0)

        try XCTUnwrap(delegates.last).didCompleteWarningHandling()
        XCTAssertEqual(completions, 1)
    }

    func testAcknowledgingWarningCannotBypassFollowingError() throws {
        var warningDelegate: DataValidatingDelegate?
        var errorCount = 0
        var completions = 0
        let runner = DataValidationRunner(validators: [
            WarningConditionViolation(onWarning: { warningDelegate = $0 }, preservesCondition: { false }),
            ErrorConditionViolation(onError: { errorCount += 1 }, preservesCondition: { false })
        ])

        runner.runValidation { completions += 1 }
        try XCTUnwrap(warningDelegate).didCompleteWarningHandling()

        XCTAssertEqual(errorCount, 1)
        XCTAssertEqual(completions, 0)
    }

    func testNewRunReevaluatesConditionsAndUsesNewCompletion() {
        var balanceAvailable = false
        var checks = 0
        var errors = 0
        var completions: [String] = []
        let runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: { errors += 1 }, preservesCondition: {
                checks += 1
                return balanceAvailable
            })
        ])

        runner.runValidation { completions.append("first") }
        balanceAvailable = true
        runner.runValidation { completions.append("second") }

        XCTAssertEqual(checks, 2)
        XCTAssertEqual(errors, 1)
        XCTAssertEqual(completions, ["second"])
    }

    func testLastValidatorWarningCompletesAfterAcknowledgement() throws {
        var warningDelegate: DataValidatingDelegate?
        var completions = 0
        let runner = DataValidationRunner(validators: [
            SucceedDataValidating(),
            WarningConditionViolation(onWarning: { warningDelegate = $0 }, preservesCondition: { false })
        ])

        runner.runValidation { completions += 1 }
        XCTAssertEqual(completions, 0)

        try XCTUnwrap(warningDelegate).didCompleteWarningHandling()

        XCTAssertEqual(completions, 1)
    }

    func testErrorConditionReturnsErrorAndReportsOnce() {
        var reported = 0
        let validator = ErrorConditionViolation(onError: { reported += 1 }, preservesCondition: { false })

        XCTAssertEqual(validator.validate(notifying: DataValidationRunner(validators: [])), .error)
        XCTAssertEqual(reported, 1)
    }

    func testErrorThrowingViolationPreservesSpecificErrorMessage() {
        var messages: [String] = []
        let validator = ErrorThrowingViolation(onError: { messages.append($0) }, preservesCondition: {
            "The recipient cannot receive this asset"
        })

        XCTAssertEqual(validator.validate(notifying: DataValidationRunner(validators: [])), .error)
        XCTAssertEqual(messages, ["The recipient cannot receive this asset"])
    }

    func testErrorThrowingViolationSucceedsWithoutReportingWhenNoError() {
        let validator = ErrorThrowingViolation(
            onError: { _ in XCTFail("Unexpected error") },
            preservesCondition: { nil }
        )

        XCTAssertNil(validator.validate(notifying: DataValidationRunner(validators: [])))
    }

    func testWarningPassesOriginalDelegateToPresenter() {
        let delegate = DataValidationRunner(validators: [])
        var reported = 0
        let validator = WarningConditionViolation(onWarning: {
            XCTAssertTrue($0 === delegate)
            reported += 1
        }, preservesCondition: { false })

        XCTAssertEqual(validator.validate(notifying: delegate), .warning)
        XCTAssertEqual(reported, 1)
    }
}

extension DataValidationRunnerTests {
    func testWarningAcknowledgementCompletesOnlyOnce() throws {
        var delegate: DataValidatingDelegate?
        var completions = 0
        let runner = DataValidationRunner(validators: [
            WarningConditionViolation(onWarning: { delegate = $0 }, preservesCondition: { false })
        ])
        runner.runValidation { completions += 1 }

        let acknowledgement = try XCTUnwrap(delegate)
        acknowledgement.didCompleteWarningHandling()
        acknowledgement.didCompleteWarningHandling()

        XCTAssertEqual(completions, 1)
    }

    func testEarlierWarningCannotAcknowledgeTheFollowingWarning() throws {
        var delegates: [DataValidatingDelegate] = []
        var completions = 0
        let runner = DataValidationRunner(validators: [
            WarningConditionViolation(onWarning: { delegates.append($0) }, preservesCondition: { false }),
            WarningConditionViolation(onWarning: { delegates.append($0) }, preservesCondition: { false })
        ])
        runner.runValidation { completions += 1 }
        let first = try XCTUnwrap(delegates.first)
        first.didCompleteWarningHandling()
        XCTAssertEqual(delegates.count, 2)

        first.didCompleteWarningHandling()
        XCTAssertEqual(completions, 0)
        try XCTUnwrap(delegates.last).didCompleteWarningHandling()
        XCTAssertEqual(completions, 1)
    }

    func testStaleWarningCannotBypassAnErrorInANewRun() throws {
        var blocked = false
        var delegate: DataValidatingDelegate?
        var completions: [String] = []
        let runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: {}, preservesCondition: { !blocked }),
            WarningConditionViolation(onWarning: { delegate = $0 }, preservesCondition: { false })
        ])
        runner.runValidation { completions.append("old") }
        let stale = try XCTUnwrap(delegate)
        blocked = true
        runner.runValidation { completions.append("new") }

        stale.didCompleteWarningHandling()

        XCTAssertEqual(completions, [])
    }

    func testUnsolicitedAcknowledgementCannotBypassAnError() {
        var completions = 0
        let runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: {}, preservesCondition: { false })
        ])
        runner.runValidation { completions += 1 }

        runner.didCompleteWarningHandling()

        XCTAssertEqual(completions, 0)
    }

    func testSynchronousAcknowledgementResumesAfterTheActualWarning() {
        var warnings = 0
        var completions = 0
        let runner = DataValidationRunner(validators: [
            SucceedDataValidating(),
            WarningConditionViolation(onWarning: {
                warnings += 1
                if warnings == 1 {
                    $0.didCompleteWarningHandling()
                }
            }, preservesCondition: { false }),
            SucceedDataValidating()
        ])

        runner.runValidation { completions += 1 }

        XCTAssertEqual(warnings, 1)
        XCTAssertEqual(completions, 1)
    }

    func testReentrantRunReplacesTheOriginalRun() throws {
        var restarted = false
        var completions: [String] = []
        var runner: DataValidationRunner?
        runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: {}, preservesCondition: {
                if !restarted {
                    restarted = true
                    runner?.runValidation { completions.append("new") }
                }
                return true
            })
        ])

        try XCTUnwrap(runner).runValidation { completions.append("old") }

        XCTAssertEqual(completions, ["new"])
    }

    func testCompletionCanStartANewRunThatWaitsForItsOwnWarning() throws {
        var requiresWarning = false
        var delegate: DataValidatingDelegate?
        var completions: [String] = []
        let runner = DataValidationRunner(validators: [
            WarningConditionViolation(onWarning: { delegate = $0 }, preservesCondition: { !requiresWarning })
        ])
        runner.runValidation {
            completions.append("first")
            requiresWarning = true
            runner.runValidation { completions.append("second") }
        }
        XCTAssertEqual(completions, ["first"])

        try XCTUnwrap(delegate).didCompleteWarningHandling()

        XCTAssertEqual(completions, ["first", "second"])
    }

    func testSuccessfulCompletionReleasesCapturedState() {
        var payload: NSObject? = NSObject()
        weak var retainedPayload = payload
        let runner = DataValidationRunner(validators: [])
        runner.runValidation { [payload] in _ = payload }

        payload = nil

        XCTAssertNil(retainedPayload)
        withExtendedLifetime(runner) {}
    }

    func testBlockingErrorReleasesCapturedCompletionState() {
        var payload: NSObject? = NSObject()
        weak var retainedPayload = payload
        let runner = DataValidationRunner(validators: [
            ErrorConditionViolation(onError: {}, preservesCondition: { false })
        ])
        runner.runValidation { [payload] in _ = payload }

        payload = nil

        XCTAssertNil(retainedPayload)
        withExtendedLifetime(runner) {}
    }

    func testTemporaryRunnerSurvivesUntilItsWarningIsAcknowledged() throws {
        var delegate: DataValidatingDelegate?
        weak var retainedRunner: DataValidationRunner?
        var completions = 0
        do {
            let runner = DataValidationRunner(validators: [
                WarningConditionViolation(onWarning: { delegate = $0 }, preservesCondition: { false })
            ])
            retainedRunner = runner
            runner.runValidation { completions += 1 }
        }
        XCTAssertNotNil(retainedRunner)

        try XCTUnwrap(delegate).didCompleteWarningHandling()
        delegate = nil

        XCTAssertEqual(completions, 1)
        XCTAssertNil(retainedRunner)
    }

    func testDiscardingWarningActionReleasesTemporaryRunnerWithoutCompleting() {
        var delegate: DataValidatingDelegate?
        weak var retainedRunner: DataValidationRunner?
        var completions = 0
        do {
            let runner = DataValidationRunner(validators: [
                WarningConditionViolation(onWarning: { delegate = $0 }, preservesCondition: { false })
            ])
            retainedRunner = runner
            runner.runValidation { completions += 1 }
        }
        XCTAssertNotNil(retainedRunner)
        XCTAssertNotNil(delegate)

        delegate = nil

        XCTAssertNil(retainedRunner)
        XCTAssertEqual(completions, 0)
    }

    func testRunnerForwardsAcknowledgementToTheRetainedWarningOnce() {
        var delegate: DataValidatingDelegate?
        var completions = 0
        let runner = DataValidationRunner(validators: [
            WarningConditionViolation(onWarning: { delegate = $0 }, preservesCondition: { false })
        ])
        runner.runValidation { completions += 1 }

        runner.didCompleteWarningHandling()
        delegate?.didCompleteWarningHandling()
        runner.didCompleteWarningHandling()

        XCTAssertEqual(completions, 1)
    }
}
