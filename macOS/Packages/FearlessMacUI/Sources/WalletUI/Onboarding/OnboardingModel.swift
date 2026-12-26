import Foundation
import Observation
import WalletCore

/// First launch and "Add Wallet": choosing a path, setting the app password,
/// offering Touch ID, then creating or importing a wallet.
@MainActor
@Observable
final class OnboardingModel: Identifiable {
    enum Mode: Equatable {
        /// No app password yet: welcome, password, then a wallet.
        case firstRun
        /// The vault is set up but holds no wallet.
        case firstWallet
        /// Adding another wallet from the main window.
        case addWallet
    }

    enum Path: String, CaseIterable, Identifiable {
        case create
        case importPhrase
        case importSeed
        case importJSON
        case encryptedFile
        case watchOnly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .create: return "Create a New Wallet"
            case .importPhrase: return "Recovery Phrase"
            case .importSeed: return "Raw Seed"
            case .encryptedFile: return "Encrypted Wallet Backup"
            case .importJSON: return "JSON Backup File"
            case .watchOnly: return "Watch-Only Address"
            }
        }

        var detail: String {
            switch self {
            case .create: return "Get a new recovery phrase for Polkadot, Ethereum and Solana accounts."
            case .importPhrase: return "12 to 24 words from Fearless or another wallet."
            case .importSeed: return "A 32-byte seed or private key as hex."
            case .encryptedFile: return "A Fearless Mac backup saved with a YubiKey or passphrase."
            case .importJSON: return "A keystore file exported from Polkadot.js or Fearless."
            case .watchOnly: return "Follow balances of an address without its keys."
            }
        }

        var symbol: String {
            switch self {
            case .create: return "plus.circle.fill"
            case .importPhrase: return "text.word.spacing"
            case .importSeed: return "number"
            case .encryptedFile: return "key.fill"
            case .importJSON: return "doc.badge.arrow.up"
            case .watchOnly: return "eye"
            }
        }

        var firstStep: Step {
            switch self {
            case .create: return .phraseReveal
            case .importPhrase: return .importPhrase
            case .importSeed: return .importSeed
            case .encryptedFile: return .encryptedFile
            case .importJSON: return .importJSON
            case .watchOnly: return .watchOnly
            }
        }
    }

    enum CreateBackup { case later, verifiedPhrase, encryptedFile }

    enum Step: Hashable {
        case welcome
        case password
        case biometrics
        case phraseReveal
        case phraseVerify
        case saveBackup
        case importPhrase
        case importSeed
        case importJSON
        case encryptedFile
        case watchOnly
        case confirm

        var title: String {
            switch self {
            case .welcome: return "Welcome"
            case .password: return "App Password"
            case .biometrics: return "Touch ID"
            case .phraseReveal: return "Recovery Phrase"
            case .phraseVerify: return "Check Your Backup"
            case .saveBackup: return "Save Encrypted Backup"
            case .importPhrase: return "Recovery Phrase"
            case .importSeed: return "Raw Seed"
            case .encryptedFile: return "Encrypted Backup"
            case .importJSON: return "JSON Backup"
            case .watchOnly: return "Watch-Only"
            case .confirm: return "Your Wallet"
            }
        }
    }

    let id = UUID()
    let mode: Mode
    @ObservationIgnored private let services: WalletServices
    @ObservationIgnored private let existingWalletCount: Int
    @ObservationIgnored private let onFinished: (Wallet) -> Void

    private(set) var step: Step = .welcome
    private(set) var history: [Step] = []
    private(set) var path: Path?
    private(set) var isWorking = false
    var errorMessage: String?

    // App password
    var password = ""
    var passwordConfirmation = ""
    private(set) var vaultInitialized: Bool
    private(set) var biometrics: BiometricsAvailability = .unavailable(reason: "")

    // Create
    var phraseLength: MnemonicLength = .words12
    private(set) var phrase: [String] = []
    var isPhraseRevealed = false
    private(set) var verification: PhraseVerification?
    private(set) var createBackup: CreateBackup = .later
    private(set) var fileBackup: WalletFileBackupModel?
    var backupVerified: Bool { createBackup == .verifiedPhrase }

    // Import
    let phraseEntry: PhraseEntryModel
    var seedHex = ""
    var seedEcosystem: Ecosystem = .substrate
    private(set) var jsonData: Data?
    private(set) var jsonFileName: String?
    var jsonPassword = ""
    var watchSubstrateAddress = ""
    var watchEVMAddress = ""
    var watchSolanaAddress = ""
    var derivation = DerivationOptions.standard

    // Confirm
    var walletName: String
    private(set) var addressPreview: WalletAddressPreview?
    /// The accounts a recovery phrase can open when earlier Fearless
    /// clients read its Substrate `///password` differently (review L8):
    /// empty unless there is a choice; the current rule first.
    private(set) var accountChoices: [WalletImportCandidate] = []
    /// The password rule of the account that will be imported; nil until a
    /// source is confirmed. Stored (and so observed) because `pendingSource`
    /// is not.
    private(set) var selectedPasswordRule: SubstratePasswordRule?
    @ObservationIgnored private var pendingSource: WalletImportSource?
    /// Bumped by every preview request and by Continue, so a preview that
    /// finishes late never replaces a newer one or the confirmation's.
    @ObservationIgnored private var previewGeneration = 0
    /// Bumped by Continue, Back, a new composition and `wipeSecrets`, so a
    /// confirmation that finishes after any of them writes nothing back.
    @ObservationIgnored private(set) var confirmationGeneration = 0
    /// What `addressPreview` was derived from on the phrase step.
    private(set) var addressPreviewKey: ImportPreviewKey?

    init(
        mode: Mode,
        services: WalletServices,
        existingWalletCount: Int = 0,
        onFinished: @escaping (Wallet) -> Void
    ) {
        self.mode = mode
        self.services = services
        self.existingWalletCount = existingWalletCount
        self.onFinished = onFinished
        vaultInitialized = mode != .firstRun
        walletName = existingWalletCount == 0 ? "My Wallet" : "Wallet \(existingWalletCount + 1)"
        let wallets = services.wallets
        phraseEntry = PhraseEntryModel(wordList: wallets.mnemonicWordList) { words in
            await wallets.validateMnemonic(words)
        }
    }

    // MARK: Derived state

    var passwordStrength: PasswordStrength { PasswordPolicy.evaluate(password) }
    var passwordsMatch: Bool { !passwordConfirmation.isEmpty && password == passwordConfirmation }
    var canSubmitPassword: Bool { passwordStrength >= .fair && passwordsMatch && !isWorking }

    /// What to tell the user about the confirmation field, if anything.
    var passwordMismatchMessage: String? {
        guard !passwordConfirmation.isEmpty, password != passwordConfirmation else { return nil }
        return "The passwords do not match."
    }

    var canGoBack: Bool { !history.isEmpty && !isWorking }

    /// Steps shown in the side panel for the chosen path.
    var outline: [Step] {
        var steps: [Step] = []
        if mode == .firstRun { steps += [.password] }
        if let path {
            switch path {
            case .create: steps += createBackup == .encryptedFile ? [.phraseReveal] : [.phraseReveal, .phraseVerify]
            default: steps += [path.firstStep]
            }
            steps += [.confirm]
            if path == .create, createBackup == .encryptedFile { steps += [.saveBackup] }
        }
        return steps
    }

    var isSeedValid: Bool {
        let cleaned = seedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = cleaned.hasPrefix("0x") ? String(cleaned.dropFirst(2)) : cleaned
        return digits.count == 64 && digits.allSatisfy(\.isHexDigit)
    }

    var canContinueImport: Bool {
        guard !isWorking else { return false }
        switch step {
        case .importPhrase: return phraseEntry.isValid
        case .importSeed: return isSeedValid
        case .importJSON: return jsonData != nil && !jsonPassword.isEmpty
        case .watchOnly:
            return !watchSubstrateAddress.trimmingCharacters(in: .whitespaces).isEmpty
                || !watchEVMAddress.trimmingCharacters(in: .whitespaces).isEmpty
                || !watchSolanaAddress.trimmingCharacters(in: .whitespaces).isEmpty
        default: return false
        }
    }

    /// True while a source is waiting on the Confirm step.
    var hasPendingSource: Bool {
        pendingSource != nil
    }

    var confirmedNexusKey: NexusKeyAlgorithm? {
        switch pendingSource {
        case let .created(_, options)?, let .mnemonic(_, options)?: return options.nexusAlgorithm
        default: return nil
        }
    }

    var canFinish: Bool {
        step == .confirm && !walletName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingSource != nil && !isWorking
    }

    /// Picks which of `accountChoices` to import. The words, paths and key
    /// type stay exactly as confirmed; only the password rule changes.
    func chooseAccount(_ rule: SubstratePasswordRule) {
        guard step == .confirm, !isWorking, case .mnemonic? = pendingSource, let source = pendingSource,
              var options = source.derivationOptions,
              let candidate = accountChoices.first(where: { $0.passwordRule == rule }) else { return }
        options.substratePasswordRule = rule
        pendingSource = source.replacingOptions(options)
        selectedPasswordRule = rule
        addressPreview = candidate.preview
        errorMessage = nil
    }

    // MARK: Navigation

    private func go(to next: Step) {
        history.append(step)
        step = next
        errorMessage = nil
    }

    func back() {
        guard canGoBack, let previous = history.popLast() else { return }
        // A confirmation being prepared belongs to the step being left, and
        // the source confirmed is dropped with the Confirm step.
        confirmationGeneration += 1
        if step == .confirm {
            // The phrase step's preview is of the options on screen, the first candidate's.
            if let first = accountChoices.first { addressPreview = first.preview }
            pendingSource = nil
            selectedPasswordRule = nil
            accountChoices = []
        }
        // Leaving the phrase hides it again; leaving the Touch ID offer declines it.
        isPhraseRevealed = false
        if step == .biometrics { clearPassword() }
        errorMessage = nil
        step = previous
        if previous == .welcome {
            path = nil
            derivation = .standard
            forgetPreview()
        }
    }

    /// The user picked how to add a wallet. Every flow starts from the
    /// standard derivation: options set on an import screen never carry
    /// over into another flow, and a wallet created here always uses the
    /// standard ones (the create flow has no Advanced options).
    func choose(_ path: Path) async {
        guard step != .saveBackup, !isWorking else { return }
        createBackup = .later
        self.path = path
        derivation = .standard
        addressPreview = nil
        addressPreviewKey = nil
        pendingSource = nil
        selectedPasswordRule = nil
        accountChoices = []
        errorMessage = nil
        if !vaultInitialized {
            go(to: .password)
        } else {
            await enterPath()
        }
    }

    private func enterPath() async {
        guard let path else { return }
        go(to: path.firstStep)
        if path == .create, phrase.isEmpty {
            await generatePhrase()
        }
    }

    // MARK: App password and Touch ID

    func submitPassword() async {
        guard canSubmitPassword else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await services.vault.initialize(password: password)
            vaultInitialized = true
            // The password step cannot be revisited once it is set.
            history = [.welcome]
            errorMessage = nil
            biometrics = await services.vault.biometricsAvailability()
            if biometrics == .available {
                step = .biometrics
            } else {
                clearPassword()
                await enterPathAfterVaultSetup()
            }
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    func enableBiometrics() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await services.vault.setBiometricsEnabled(true, password: password)
            biometrics = .enabled
            clearPassword()
            await enterPathAfterVaultSetup()
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    func skipBiometrics() async {
        clearPassword()
        await enterPathAfterVaultSetup()
    }

    private func enterPathAfterVaultSetup() async {
        guard let path else {
            step = .welcome
            return
        }
        // "Back" from the first wallet step returns to the choice of path.
        history = [.welcome]
        step = path.firstStep
        errorMessage = nil
        if path == .create, phrase.isEmpty {
            await generatePhrase()
        }
    }

    private func clearPassword() {
        password = ""
        passwordConfirmation = ""
    }

    // MARK: Create

    func generatePhrase() async {
        isWorking = true
        defer { isWorking = false }
        isPhraseRevealed = false
        verification = nil
        createBackup = .later
        do {
            phrase = try await services.wallets.generateMnemonic(length: phraseLength)
            errorMessage = nil
        } catch {
            phrase = []
            errorMessage = ErrorText.message(for: error)
        }
    }

    func setPhraseLength(_ length: MnemonicLength) async {
        guard length != phraseLength else { return }
        phraseLength = length
        await generatePhrase()
    }

    func hidePhrase() {
        isPhraseRevealed = false
    }

    /// From the phrase to the backup check.
    func beginVerification() {
        guard !phrase.isEmpty else { return }
        isPhraseRevealed = false
        createBackup = .later
        verification = PhraseVerification(words: phrase, wordList: phraseEntry.wordList)
        go(to: .phraseVerify)
    }

    /// The check passed: the wallet will be marked as backed up.
    func completeVerification() async {
        guard verification?.isComplete == true else { return }
        await confirmCreatedWallet(backup: .verifiedPhrase)
    }

    func useEncryptedBackup() async {
        await confirmCreatedWallet(backup: .encryptedFile)
    }

    /// Skip the check; the wallet keeps a backup warning until it is done.
    func backUpLater() async {
        await confirmCreatedWallet(backup: .later)
    }

    private func confirmCreatedWallet(backup: CreateBackup) async {
        guard !isWorking, step == .phraseReveal || step == .phraseVerify, let source = createdSource() else { return }
        isPhraseRevealed = false
        createBackup = backup
        await prepareConfirmation(source: source, current: createdSource)
    }

    // MARK: Import

    func setJSON(data: Data, fileName: String) {
        jsonData = data
        jsonFileName = fileName
        errorMessage = nil
    }

    func clearJSON() {
        jsonData = nil
        jsonFileName = nil
    }

    /// Reads a dropped or chosen keystore file. Files over 1 MB are refused.
    func loadJSON(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard data.count <= 1_048_576 else {
                errorMessage = "That file is too large to be a wallet backup."
                return
            }
            guard (try? JSONSerialization.jsonObject(with: data)) != nil else {
                errorMessage = "That file is not a JSON backup."
                return
            }
            setJSON(data: data, fileName: url.lastPathComponent)
        } catch {
            errorMessage = "The file could not be read."
        }
    }

    private var importSource: WalletImportSource? {
        switch step {
        case .importPhrase:
            return .mnemonic(words: phraseEntry.normalizedWords, options: derivation)
        case .importSeed:
            return .seed(hex: seedHex.trimmingCharacters(in: .whitespacesAndNewlines), ecosystem: seedEcosystem, options: derivation)
        case .importJSON:
            guard let jsonData else { return nil }
            return .json(data: jsonData, password: jsonPassword)
        case .watchOnly:
            let substrate = watchSubstrateAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            let evm = watchEVMAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            let solana = watchSolanaAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            return .watchOnly(substrateAddress: substrate.isEmpty ? nil : substrate, evmAddress: evm.isEmpty ? nil : evm,
                              solanaAddress: solana.isEmpty ? nil : solana)
        default:
            return nil
        }
    }

    /// What Continue was asked to confirm: taken when the click has
    /// committed the fields, and checked again after validation and after
    /// the addresses are derived.
    struct ContinueRequest {
        fileprivate let generation: Int
        fileprivate let step: Step
        fileprivate let source: WalletImportSource?
    }

    /// Nil while a confirmation is already being prepared: a repeated
    /// Continue or Return then leaves the first one alone.
    func continueRequest() -> ContinueRequest? {
        guard !isWorking else { return nil }
        confirmationGeneration += 1
        return ContinueRequest(generation: confirmationGeneration, step: step, source: importSource)
    }

    func continueImport() async {
        await continueImport(continueRequest())
    }

    /// Continues with exactly the input of `request`, if nothing changed it
    /// since (a new composition, an edit, Back or a wipe).
    func continueImport(_ request: ContinueRequest?) async {
        guard let request, request.generation == confirmationGeneration, request.step == step,
              canContinueImport, let source = importSource, let requested = request.source,
              Self.sameSource(source, requested) else { return }
        await prepareConfirmation(source: source, generation: request.generation)
    }

    /// Asks the engine which addresses the source gives and moves to the
    /// last step. Stays put, with the reason, if the source is not usable.
    /// Drops a confirmation still being prepared (the input changed).
    func invalidatePendingConfirmation() {
        confirmationGeneration += 1
    }

    /// The source of the create path: the phrase made here.
    private func createdSource() -> WalletImportSource? {
        phrase.isEmpty ? nil : .created(words: phrase, options: DerivationOptions(nexusAlgorithm: derivation.nexusAlgorithm))
    }

    /// True while a confirmation started at `generation` from `source` on
    /// `startStep` still matches what `current` reads now, byte for byte.
    private func confirmationIsCurrent(
        _ generation: Int,
        source: WalletImportSource,
        startStep: Step,
        current: () -> WalletImportSource?
    ) -> Bool {
        guard generation == confirmationGeneration, step == startStep, let now = current() else { return false }
        return Self.sameSource(now, source)
    }

    private static func sameSource(_ lhs: WalletImportSource, _ rhs: WalletImportSource) -> Bool {
        let sameOptions = { (a: DerivationOptions, b: DerivationOptions) in ExactDerivationOptions(a) == ExactDerivationOptions(b) }
        let sameOptional = { (a: String?, b: String?) in
            switch (a, b) {
            case (nil, nil): return true
            case let (a?, b?): return ExactText.same(a, b)
            default: return false
            }
        }
        switch (lhs, rhs) {
        case let (.mnemonic(words1, options1), .mnemonic(words2, options2)),
             let (.created(words1, options1), .created(words2, options2)):
            return words1.elementsEqual(words2, by: ExactText.same) && sameOptions(options1, options2)
        case let (.seed(hex1, ecosystem1, options1), .seed(hex2, ecosystem2, options2)):
            return ExactText.same(hex1, hex2) && ecosystem1 == ecosystem2 && sameOptions(options1, options2)
        case let (.json(data1, password1), .json(data2, password2)):
            return data1 == data2 && ExactText.same(password1, password2)
        case let (.watchOnly(substrate1, evm1, solana1), .watchOnly(substrate2, evm2, solana2)):
            return sameOptional(substrate1, substrate2) && sameOptional(evm1, evm2) && sameOptional(solana1, solana2)
        default:
            return false
        }
    }

    /// `current` reads the source on screen now; the import screens' by default.
    /// `generation` is the request's (a new one otherwise); `current` reads
    /// the source on screen now, the import screens' by default.
    private func prepareConfirmation(
        source: WalletImportSource,
        generation requested: Int? = nil,
        current: (() -> WalletImportSource?)? = nil
    ) async {
        let current = current ?? { [unowned self] in self.importSource }
        previewGeneration += 1
        if requested == nil { confirmationGeneration += 1 }
        let generation = requested ?? confirmationGeneration
        let startStep = step
        let key = livePreviewKey
        isWorking = true
        defer { isWorking = false }
        do {
            // A recovery phrase may open more than one account (review L8);
            // every other source opens exactly the one it describes.
            let candidates: [WalletImportCandidate]
            if case .mnemonic = source {
                candidates = try await services.wallets.importCandidates(for: source)
            } else {
                candidates = try await [WalletImportCandidate(
                    options: source.derivationOptions ?? .standard,
                    preview: services.wallets.previewAddresses(for: source)
                )]
            }
            // Cleared, edited, left or wiped meanwhile: nothing is confirmed.
            guard confirmationIsCurrent(generation, source: source, startStep: startStep, current: current) else { return }
            guard let first = candidates.first else { throw WalletError.unknown("No account could be derived.") }
            addressPreview = first.preview
            addressPreviewKey = key
            if case .mnemonic = source, let options = source.derivationOptions,
               ExactDerivationOptions(first.options) == ExactDerivationOptions(options) {
                accountChoices = candidates.count > 1 ? candidates : []
            } else {
                accountChoices = []
            }
            pendingSource = source
            selectedPasswordRule = source.derivationOptions?.substratePasswordRule
            go(to: .confirm)
        } catch {
            guard confirmationIsCurrent(generation, source: source, startStep: startStep, current: current) else { return }
            errorMessage = ErrorText.message(for: error)
        }
    }

    /// The validated words and exact options on the phrase step; nil until
    /// the phrase is valid.
    var livePreviewKey: ImportPreviewKey? {
        guard step == .importPhrase, phraseEntry.isValid else { return nil }
        return ImportPreviewKey(words: phraseEntry.normalizedWords, options: ExactDerivationOptions(derivation))
    }

    /// The preview of exactly the words and options on screen, or nil while
    /// it is being derived. A preview of earlier input is never shown.
    var livePreview: WalletAddressPreview? {
        guard let key = livePreviewKey, key == addressPreviewKey else { return nil }
        return addressPreview
    }

    /// Refreshes the preview after the words or a derivation option changed.
    /// The result is kept only if it still belongs to the input on screen.
    func refreshPreview() async {
        guard let key = livePreviewKey else {
            // The phrase is no longer valid (Clear, an edit): forget the
            // preview and what it was derived from.
            if step == .importPhrase { forgetPreview() }
            return
        }
        previewGeneration += 1
        let generation = previewGeneration
        let preview = try? await services.wallets.previewAddresses(for: .mnemonic(words: key.words, options: key.options.options))
        guard generation == previewGeneration, livePreviewKey == key else { return }
        addressPreview = preview
        addressPreviewKey = key
    }

    // MARK: Finish

    /// Stores the wallet. The engine stores a phrase created here as not
    /// backed up and everything else as backed up; a created wallet is
    /// marked backed up after phrase verification or a successful file backup.
    func finish() async {
        guard canFinish, let source = pendingSource else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let name = walletName.trimmingCharacters(in: .whitespacesAndNewlines)
            let generation = confirmationGeneration
            var wallet = try await services.wallets.addWallet(name: name, source: source)
            if path == .create, backupVerified, !wallet.isBackedUp {
                do {
                    try await services.wallets.markBackedUp(wallet.id)
                    wallet.isBackedUp = true
                } catch {
                    // The wallet exists; the reminder simply stays until the check is repeated.
                }
            }
            if path == .create, createBackup == .encryptedFile {
                let availability = await services.vault.biometricsAvailability()
                guard generation == confirmationGeneration else { return }
                wipeSecrets()
                biometrics = availability
                // The wallet is already committed. Finish or cancel the export without creating it again.
                history.removeAll()
                fileBackup = WalletFileBackupModel(wallet: wallet, services: services, didSave: {})
                step = .saveBackup
            } else {
                wipeSecrets()
                onFinished(wallet)
            }
        } catch {
            errorMessage = ErrorText.message(for: error)
        }
    }

    func finishFileBackup() {
        guard let wallet = fileBackup?.wallet else { return }
        wipeSecrets()
        onFinished(wallet)
    }

    /// Drops the address preview and the words and options it came from.
    private func forgetPreview() {
        previewGeneration += 1
        addressPreview = nil
        addressPreviewKey = nil
        accountChoices = []
        selectedPasswordRule = nil
    }

    func confirmFile(_ file: MacWalletRecoveryFile, generation: Int) async throws {
        guard step == .encryptedFile, !isWorking, confirmationGeneration == generation else { throw CancellationError() }
        isWorking = true
        defer { isWorking = false }
        let preview = try await services.wallets.previewAddresses(for: file.material.source)
        guard generation == confirmationGeneration, step == .encryptedFile else { throw CancellationError() }
        guard file.matches(preview) else { throw WalletError.storage("The backup did not reproduce its saved accounts.") }
        pendingSource = file.material.source
        addressPreview = preview
        selectedPasswordRule = pendingSource?.derivationOptions?.substratePasswordRule
        accountChoices = []
        walletName = file.name
        go(to: .confirm)
    }

    func wipeSecrets() {
        fileBackup?.close()
        fileBackup = nil
        forgetPreview()
        confirmationGeneration += 1
        derivation = .standard
        phrase = []
        verification = nil
        isPhraseRevealed = false
        phraseEntry.clear()
        seedHex = ""
        jsonData = nil
        jsonFileName = nil
        jsonPassword = ""
        pendingSource = nil
        clearPassword()
    }
}
