import XCTest
import SSFModels
@testable import fearless

final class AccountImportRoutingContractTests: XCTestCase {
    func testProceedBeforeMetadataDoesNotImportOrNavigate() {
        let fixture = AccountImportContractFixture(deliverMetadata: false)
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
        XCTAssertTrue(fixture.interactor.chainRequests.isEmpty)
        XCTAssertTrue(fixture.wireframe.sheets.isEmpty)
        XCTAssertTrue(fixture.wireframe.nextSteps.isEmpty)
    }

    func testMnemonicRequestUsesNormalizedPhraseNameCryptoAndBothPaths() throws {
        let fixture = AccountImportContractFixture(crypto: .ed25519)
        fixture.fill(source: "  " + accountImportContractPhrase.replacingOccurrences(of: " ", with: " \n ") + "  ")
        fixture.presenter.proceed()
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .mnemonic(data) = request.source else { return XCTFail("Expected mnemonic request") }
        XCTAssertEqual(data.mnemonic.toString(), accountImportContractPhrase)
        XCTAssertEqual(fixture.interactor.parsedPhrases, [accountImportContractPhrase])
        XCTAssertEqual(data.substrateDerivationPath, "//Alice")
        XCTAssertEqual(data.ethereumDerivationPath, "//44//60//0/0/1")
        XCTAssertEqual(request.username, "Restored wallet")
        XCTAssertEqual(request.cryptoType, .ed25519)
        XCTAssertNil(request.defaultChainId)
    }

    func testRepeatedProceedWhileImportPendingProducesOneRequest() {
        let fixture = AccountImportContractFixture()
        fixture.fill()
        fixture.presenter.proceed(); fixture.presenter.proceed()
        XCTAssertEqual(fixture.interactor.metaRequests.count, 1)
        XCTAssertEqual(fixture.interactor.parsedPhrases.count, 1)
    }

    func testImportFailureUnlocksRetryWithCurrentInput() {
        let fixture = AccountImportContractFixture()
        fixture.fill(); fixture.presenter.proceed()
        fixture.presenter.didReceiveAccountImport(error: NSError(domain: "import-fixture", code: 1))
        fixture.presenter.usernameViewModel?.inputHandler.changeValue(to: "Retried wallet")
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.interactor.metaRequests.count, 2)
        XCTAssertEqual(fixture.interactor.metaRequests.last?.username, "Retried wallet")
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
    }

    func testMnemonicParserFailureReportsErrorAndAllowsCorrection() {
        let fixture = AccountImportContractFixture()
        fixture.fill(); fixture.interactor.rejectMnemonic = true
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
        XCTAssertEqual(fixture.wireframe.errors.count, 1)
        fixture.interactor.rejectMnemonic = false
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.interactor.metaRequests.count, 1)
    }

    func testUnhandledImportErrorFallsBackToGenericPresentation() {
        let fixture = AccountImportContractFixture()
        fixture.wireframe.handlesError = false
        fixture.presenter.didReceiveAccountImport(error: NSError(domain: "import-fixture", code: 2))
        XCTAssertEqual(fixture.wireframe.errors.count, 2)
        XCTAssertTrue(fixture.wireframe.errors.last is CommonError)
    }

    func testCompletionRoutesUsingOriginalFlow() {
        let fixture = AccountImportContractFixture()
        fixture.fill(); fixture.presenter.proceed(); fixture.presenter.didCompleteAccountImport()
        XCTAssertEqual(fixture.wireframe.completedFlows.count, 1)
        guard case .wallet(step: .substrate)? = fixture.wireframe.completedFlows.first
        else { return XCTFail("Wrong completion flow") }
    }

    func testSeedWithoutEthereumProducesSubstrateOnlyRequest() throws {
        let fixture = AccountImportContractFixture(source: .seed)
        let seed = String(repeating: "ab", count: 32)
        fixture.fill(source: seed); fixture.presenter.proceed()
        let sheet = try XCTUnwrap(fixture.wireframe.sheets.last)
        XCTAssertEqual(sheet.actions.count, 2)
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
        try fixture.chooseAction(1)
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .seed(data) = request.source else { return XCTFail("Expected seed request") }
        XCTAssertEqual(data.substrateSeed, seed)
        XCTAssertEqual(data.substrateDerivationPath, "//Alice")
        XCTAssertNil(data.ethereumSeed); XCTAssertNil(data.ethereumDerivationPath)
    }

    func testSeedWithEthereumTransfersFirstStepAndWaitsForSecond() throws {
        let fixture = AccountImportContractFixture(source: .seed, crypto: .ed25519)
        let seed = String(repeating: "ab", count: 32)
        fixture.fill(source: seed); fixture.presenter.proceed()
        try fixture.chooseAction(0)
        let next = try XCTUnwrap(fixture.wireframe.nextSteps.first)
        XCTAssertEqual(next.sourceType, .seed); XCTAssertEqual(next.source, seed)
        XCTAssertEqual(next.username, "Restored wallet"); XCTAssertEqual(next.cryptoType, .ed25519)
        XCTAssertEqual(next.derivationPath, "//Alice")
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
    }

    func testSeedSecondStepCombinesBothSourcesAndPreservesFirstIdentity() throws {
        let previous = AccountImportContractFixture.previous(source: .seed)
        let fixture = AccountImportContractFixture(source: .seed, flow: .wallet(step: .ethereum(data: previous)))
        fixture.presenter.setup()
        let seed = String(repeating: "cd", count: 32)
        fixture.fill(source: seed, name: "Ignored second name")
        fixture.presenter.proceed()
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .seed(data) = request.source else { return XCTFail("Expected seed request") }
        XCTAssertEqual(data.substrateSeed, previous.source); XCTAssertEqual(data.ethereumSeed, seed)
        XCTAssertEqual(data.substrateDerivationPath, previous.derivationPath)
        XCTAssertEqual(data.ethereumDerivationPath, "//44//60//0/0/1")
        XCTAssertEqual(request.username, previous.username); XCTAssertEqual(request.cryptoType, previous.cryptoType)
        XCTAssertTrue(fixture.wireframe.sheets.isEmpty)
    }

    func testKeystoreWithoutEthereumForwardsJsonAndPasswordToInteractor() throws {
        let fixture = AccountImportContractFixture(source: .keystore)
        fixture.fill(source: "{\"fixture\":true}"); fixture.presenter.proceed()
        try fixture.chooseAction(1)
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .keystore(data) = request.source else { return XCTFail("Expected keystore request") }
        XCTAssertEqual(data.substrateKeystore, "{\"fixture\":true}")
        XCTAssertEqual(data.substratePassword, "fixture password")
        XCTAssertNil(data.ethereumKeystore); XCTAssertNil(data.ethereumPassword)
    }

    func testKeystoreSecondStepKeepsPasswordsPairedWithTheirSources() throws {
        let previous = AccountImportContractFixture.previous(source: .keystore)
        let fixture = AccountImportContractFixture(source: .keystore, flow: .wallet(step: .ethereum(data: previous)))
        fixture.presenter.setup(); fixture.fill(source: "{\"ethereum\":true}", password: "second password")
        fixture.presenter.proceed()
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .keystore(data) = request.source else { return XCTFail("Expected keystore request") }
        XCTAssertEqual(data.substrateKeystore, previous.source); XCTAssertEqual(
            data.substratePassword,
            previous.password
        )
        XCTAssertEqual(data.ethereumKeystore, "{\"ethereum\":true}"); XCTAssertEqual(
            data.ethereumPassword,
            "second password"
        )
        XCTAssertEqual(request.username, previous.username); XCTAssertEqual(request.cryptoType, previous.cryptoType)
    }

    func testBlankEthereumPathUsesDefaultPath() throws {
        let fixture = AccountImportContractFixture()
        fixture.fill(substrate: "", ethereum: ""); fixture.presenter.proceed()
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .mnemonic(data) = request.source else { return XCTFail("Expected mnemonic request") }
        XCTAssertEqual(data.substrateDerivationPath, "")
        XCTAssertEqual(data.ethereumDerivationPath, DerivationPathConstants.defaultEthereum)
    }

    func testZeroPathChoicePreservesZeroPath() throws {
        let fixture = AccountImportContractFixture()
        fixture.fill(ethereum: DerivationPathConstants.zerosEthereum); fixture.presenter.proceed()
        XCTAssertTrue(fixture.interactor.metaRequests.isEmpty)
        try fixture.chooseAction(1)
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .mnemonic(data) = request.source else { return XCTFail("Expected mnemonic request") }
        XCTAssertEqual(data.ethereumDerivationPath, DerivationPathConstants.zerosEthereum)
    }

    /// Regression hypothesis: the English action explicitly says "Empty", but current
    /// resolveEmptyDerivationPath copies the zero path into both action requests.
    func testEmptyPathChoicePassesAnExplicitlyEmptyPath() throws {
        let fixture = AccountImportContractFixture()
        fixture.fill(ethereum: DerivationPathConstants.zerosEthereum); fixture.presenter.proceed()
        try fixture.chooseAction(0)
        let request = try XCTUnwrap(fixture.interactor.metaRequests.first)
        guard case let .mnemonic(data) = request.source else { return XCTFail("Expected mnemonic request") }
        XCTAssertEqual(data.ethereumDerivationPath, "")
    }
}
