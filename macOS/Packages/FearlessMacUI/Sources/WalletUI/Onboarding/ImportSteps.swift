import DesignSystem
import SwiftUI
import UniformTypeIdentifiers
import WalletCore

// MARK: - Recovery phrase

struct ImportPhraseStep: View {
    @Bindable var model: OnboardingModel
    let compact: Bool
    var onCancel: (() -> Void)?

    @State private var showAdvanced = false
    @State private var secretFields: SecretFieldGroup
    @Environment(\.staticRendering) private var staticRendering

    /// `secretFields` is for tests; the step makes its own otherwise.
    init(model: OnboardingModel, compact: Bool, onCancel: (() -> Void)? = nil, secretFields: SecretFieldGroup? = nil) {
        self.model = model
        self.compact = compact
        self.onCancel = onCancel
        _secretFields = State(initialValue: secretFields ?? SecretFieldGroup())
    }

    private var entry: PhraseEntryModel { model.phraseEntry }


    var body: some View {
        StepScaffold(
            title: "Enter Your Recovery Phrase",
            subtitle: "Type the words in order, or paste the whole phrase into any field. The same phrase gives the same addresses as on iPhone, Android and the browser extension.",
            compact: compact
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Picker("Words", selection: Binding(get: { entry.wordCount }, set: { count in
                        Self.replaceWords(entry.indicesRemoved(bySettingWordCount: count), in: entry, fields: secretFields) {
                            entry.setWordCount(count)
                        }
                    })) {
                        ForEach(PhraseEntryModel.lengths, id: \.self) { count in
                            Text("\(count) words").tag(count)
                        }
                    }
                    .frame(width: 150)
                    .labelsHidden()
                    .accessibilityLabel("Number of words")
                    Button {
                        if let text = Clipboard.shared.string() { Self.paste(text, at: 0, into: entry, fields: secretFields) }
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                    }
                    .help("Paste a whole phrase from the clipboard")
                    Button("Clear") { Self.replaceWords(0..<entry.wordCount, in: entry, fields: secretFields) { entry.clear() } }
                        .disabled(entry.filledCount == 0 && !secretFields.composing.contains(where: \.isWord))
                    Spacer()
                    Text("\(entry.filledCount) of \(entry.wordCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(entry.filledCount) of \(entry.wordCount) words entered")
                }
                .controlSize(.small)

                // Built eagerly, so a field that focus moves to exists as soon
                // as the grid is laid out.
                WordGridLayout(columns: entry.wordCount > 12 ? 4 : 3, spacing: 8) {
                    ForEach(0..<entry.wordCount, id: \.self) { index in
                        wordField(index)
                    }
                }

                suggestionBar

                if let problem = entry.problem {
                    InlineMessage(problem, kind: .error)
                } else if entry.isValidating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Checking the phrase…").font(.callout).foregroundStyle(.secondary)
                    }
                } else if entry.isValid {
                    InlineMessage("The phrase is valid.", kind: .success)
                }

                NexusKeyPicker(selection: $model.derivation.nexusAlgorithm).disabled(model.isWorking)
                if model.derivation.substrateDerivationPath.contains("///") || model.derivation.evmDerivationPath.contains("///") {
                    InlineMessage("The derivation password changes both Nexus addresses. Android and iOS use the words alone for Nexus. Check the original address before receiving funds.", kind: .warning)
                }
                DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                    DerivationOptionsForm(options: $model.derivation, showsEVM: true)
                        .padding(.top, 8)
                }
                // Keyed by the validated words and the options byte for byte
                // (é and e + ◌́ are equal strings but derive different accounts).
                .onChange(of: model.livePreviewKey, initial: true) { _, _ in Task { await model.refreshPreview() } }

                // Only a preview of the words and options on screen is shown:
                // none while a word or path is still being composed.
                if !secretFields.isComposing, let preview = model.livePreview {
                    AddressPreviewCard(preview: preview)
                }
                ScreenSharingHint()
                if let error = model.errorMessage {
                    InlineMessage(error, kind: .error)
                }
            }
        } footer: {
            StepBackButtons(model: model, onCancel: onCancel)
            Spacer()
            StepProgress(isWorking: model.isWorking)
            Button("Continue") { continueImport() }
                .brandProminentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canContinueImport)
        }
        .environment(\.secretFieldGroup, secretFields)
        .background(CaptureProtection(isActive: !staticRendering))
        .onAppear {
            // A new composition means the input is changing: a confirmation
            // still being prepared is dropped at once.
            secretFields.onCompositionStart = { [weak model] in model?.invalidatePendingConfirmation() }
            if entry.focusedIndex == nil { entry.focusedIndex = 0 }
        }
    }

    private func wordField(_ index: Int) -> some View {
        let unknown = entry.isUnknown(index)
        let focused = entry.focusedIndex == index
        return HStack(spacing: 5) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .trailing)
                .accessibilityHidden(true)
            // An AppKit field with its own editor: Roman-script input sources
            // only, and AppKit's spelling, grammar, correction, replacement,
            // completion, smart punctuation, prediction, math completion,
            // Writing Tools, Share and Look Up off. (The Roman mode of an input
            // method can still receive the keys.)
            SecretTextField(
                entry: .recoveryWord,
                text: Binding(get: { entry.words[safe: index] ?? "" }, set: { entry.setText($0, at: index) }),
                style: .plain,
                accessibilityLabel: unknown ? "Word \(index + 1), not in the word list" : "Word \(index + 1)",
                isFocused: focused,
                groupID: .word(index),
                onFocusChange: { isFocused in focusChanged(isFocused, at: index) },
                onCommand: { command in handle(command, at: index) },
                onPaste: { text in pasted(text, at: index) }
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    unknown ? BrandColor.failure : (focused ? BrandColor.accent : Color.primary.opacity(0.15)),
                    lineWidth: unknown || focused ? 1.5 : 0.5
                )
        }
        .overlay(alignment: .trailing) {
            if unknown {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(BrandColor.failure)
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Words from the list that start with what is typed in the focused field.
    private var suggestionBar: some View {
        let index = entry.focusedIndex ?? -1
        let suggestions = entry.suggestions(at: index)
        return HStack(spacing: 6) {
            if suggestions.isEmpty {
                Text("Suggestions appear here as you type. Press Tab to accept the first one.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(Array(suggestions.enumerated()), id: \.element) { position, word in
                    Button {
                        entry.acceptSuggestion(word, at: index)
                    } label: {
                        Text(word).font(.system(.callout, design: .monospaced))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(position == 0 ? BrandColor.accent : nil)
                    .accessibilityLabel("Use \(word)")
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: 24)
    }

    private func focusChanged(_ isFocused: Bool, at index: Int) {
        if isFocused {
            if entry.focusedIndex != index { entry.focusedIndex = index }
        } else if entry.focusedIndex == index {
            entry.focusedIndex = nil
        }
    }

    /// Space and Return accept the first suggestion or move on; Tab accepts
    /// the first suggestion, or moves between the words like Shift-Tab.
    /// Keyboard focus moves before the key returns, so the next key lands
    /// in the next word.
    private func handle(_ command: SecretTextField.Command, at index: Int) -> Bool {
        switch command {
        case .space, .submit:
            acceptOrAdvance(index)
            return true
        case .tab:
            if let first = entry.suggestions(at: index).first {
                entry.acceptSuggestion(first, at: index)
                secretFields.move(to: entry.focusedIndex.map(SecretFieldID.word))
                return true
            }
            guard index + 1 < entry.wordCount else { return false }
            moveFocus(to: index + 1)
            return true
        case .backtab:
            guard index > 0 else { return false }
            moveFocus(to: index - 1)
            return true
        }
    }

    private func moveFocus(to index: Int?) {
        entry.focusedIndex = index
        secretFields.move(to: index.map(SecretFieldID.word))
    }

    /// Several words pasted or dropped into a field go to the grid as they
    /// are, replacing the field's text rather than joining it; one word is
    /// pasted as usual.
    private func pasted(_ text: String, at index: Int) -> Bool {
        guard PhraseEntryModel.tokens(in: text).count > 1 else { return false }
        Self.paste(text, at: index, into: entry, fields: secretFields)
        return true
    }

    private func acceptOrAdvance(_ index: Int) {
        let text = entry.words[safe: index] ?? ""
        let suggestions = entry.suggestions(at: index)
        if !text.isEmpty, !entry.wordList.contains(text), let first = suggestions.first {
            entry.acceptSuggestion(first, at: index)
            secretFields.move(to: entry.focusedIndex.map(SecretFieldID.word))
        } else if index + 1 < entry.wordCount {
            moveFocus(to: index + 1)
        } else if entry.isComplete, !model.isWorking {
            // The last word: Continue's own check decides, even while the
            // phrase is still being validated.
            continueImport()
        }
    }

    /// Commits compositions, then continues once the phrase they leave is
    /// checked, so a valid phrase continues on the first click.
    private func continueImport() {
        secretFields.finishComposition()
        let request = model.continueRequest()
        Task { await Self.continueAfterCommit(model, request) }
    }

    /// Waits for the phrase to be checked, then continues with exactly the
    /// input `request` took, if nothing changed it meanwhile.
    static func continueAfterCommit(_ model: OnboardingModel, _ request: OnboardingModel.ContinueRequest?) async {
        guard request != nil else { return }
        await model.phraseEntry.revalidate()
        await model.continueImport(request)
    }

    /// Replaces the words at `indices` (Clear, word count, paste): their
    /// unfinished compositions are discarded first, so they cannot be
    /// committed over the new words, and they show their new text before the
    /// next key. Other words and the path fields keep their compositions.
    static func replaceWords(_ indices: Range<Int>, in entry: PhraseEntryModel, fields: SecretFieldGroup, _ change: () -> Void) {
        let replaced: (SecretFieldID) -> Bool = { id in
            if case .word(let index) = id { return indices.contains(index) }
            return false
        }
        fields.cancelComposition(where: replaced)
        change()
        fields.showBindingText(where: \.isWord)
    }

    /// A pasted phrase: the grid takes the words, and keyboard focus moves
    /// past them with the caret after the last one, before the next key.
    /// Moving focus commits compositions in the words it does not replace.
    static func paste(_ text: String, at index: Int, into entry: PhraseEntryModel, fields: SecretFieldGroup) {
        replaceWords(entry.indicesReplaced(bySetting: text, at: index), in: entry, fields: fields) { entry.setText(text, at: index) }
        fields.move(to: entry.focusedIndex.map(SecretFieldID.word), caretAtEnd: true)
    }
}

/// The recovery-word grid: equal columns, rows as tall as their tallest
/// field. Unlike LazyVGrid it makes every field at once, and a field keeps
/// its identity when the column count changes.
struct WordGridLayout: Layout {
    let columns: Int
    let spacing: CGFloat

    private func metrics(width: CGFloat, subviews: Subviews) -> (cell: CGFloat, row: CGFloat, rows: Int) {
        let columns = max(columns, 1)
        let cell = max((width - spacing * CGFloat(columns - 1)) / CGFloat(columns), 0)
        let row = subviews.map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
        let rows = (subviews.count + columns - 1) / columns
        return (cell, row, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? CGFloat(columns) * 160
        let (_, row, rows) = metrics(width: width, subviews: subviews)
        return CGSize(width: width, height: rows == 0 ? 0 : CGFloat(rows) * row + CGFloat(rows - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (cell, row, _) = metrics(width: bounds.width, subviews: subviews)
        let columns = max(columns, 1)
        for (index, subview) in subviews.enumerated() {
            let origin = CGPoint(
                x: bounds.minX + CGFloat(index % columns) * (cell + spacing),
                y: bounds.minY + CGFloat(index / columns) * (row + spacing)
            )
            subview.place(at: origin, proposal: ProposedViewSize(width: cell, height: row))
        }
    }
}

extension Array {
    /// The element at `index`, or nil when it is out of range.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// Crypto type and derivation paths. The defaults match the Fearless apps
/// on iPhone and Android. A path may end in a `///password`, so both path
/// fields are secret fields that keep every input source (for Unicode
/// passwords) and pass the text to derivation exactly as typed.
struct DerivationOptionsForm: View {
    @Binding var options: DerivationOptions
    let showsEVM: Bool
    @Environment(\.secretFieldGroup) private var secretFields

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Polkadot key type").gridColumnAlignment(.trailing)
                Picker("Polkadot key type", selection: $options.substrateCryptoType) {
                    ForEach(CryptoType.allCases, id: \.self) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 300, alignment: .leading)
            }
            GridRow {
                Text("Polkadot derivation path")
                SecretTextField(
                    entry: .derivationPath,
                    placeholder: "None, for example //polkadot",
                    text: $options.substrateDerivationPath,
                    accessibilityLabel: "Polkadot derivation path",
                    groupID: .substratePath
                )
                .frame(maxWidth: 300)
            }
            if showsEVM {
                GridRow {
                    Text("Ethereum derivation path")
                    HStack(spacing: 6) {
                        SecretTextField(
                            entry: .derivationPath,
                            placeholder: DerivationOptions.defaultEVMPath,
                            text: $options.evmDerivationPath,
                            accessibilityLabel: "Ethereum derivation path",
                            groupID: .evmPath
                        )
                        .frame(maxWidth: 300)
                        if options.evmDerivationPath != DerivationOptions.defaultEVMPath
                            || secretFields?.composing.contains(.evmPath) == true {
                            Button("Reset") { Self.resetEVMPath($options, fields: secretFields) }
                                .controlSize(.small)
                        }
                    }
                }
            }
            if DerivationPath.hasLineBreak(options.substrateDerivationPath)
                || (showsEVM && DerivationPath.hasLineBreak(options.evmDerivationPath)) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    // Kept exactly as entered, since derivation uses every character.
                    InlineMessage("A derivation path contains a line break. Remove it unless the wallet was made with one.", kind: .warning)
                }
            }
            GridRow {
                Color.clear.frame(width: 1, height: 1)
                Text("Leave these as they are unless the wallet was made with other settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

extension DerivationOptionsForm {
    /// The Reset button: the Ethereum path goes back to the default. Only
    /// that field's unfinished composition is discarded.
    static func resetEVMPath(_ options: Binding<DerivationOptions>, fields: SecretFieldGroup?) {
        fields?.cancelComposition { $0 == .evmPath }
        options.wrappedValue.evmDerivationPath = DerivationOptions.defaultEVMPath
        fields?.showBindingText { $0 == .evmPath }
    }
}

/// The addresses an import would produce.
struct AddressPreviewCard: View {
    let preview: WalletAddressPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Addresses of this wallet")
                .font(.callout.weight(.medium))
            if let substrate = preview.substrate {
                row(name: "Polkadot", iconName: "Polkadot", accent: "#E6007A", address: substrate)
            }
            if let evm = preview.evm {
                row(name: "Ethereum", iconName: "Ethereum", accent: "#627EEA", address: evm)
            }
            if let solana = preview.solana {
                row(name: "Solana", iconName: "Solana", accent: "#9945FF", address: solana)
            }
            if let bitcoin = preview.bitcoin {
                row(name: "Bitcoin", iconName: "Bitcoin", accent: "#F7931A", address: bitcoin)
            }
            if preview.substrate == nil, preview.evm == nil, preview.solana == nil, preview.bitcoin == nil {
                Text("No address could be derived.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 12)
    }

    private func row(name: String, iconName: String, accent: String, address: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ChainIconView(name: name, iconName: iconName, accentHex: accent, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.callout.weight(.medium))
                FullAddressText(address)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            CopyButton(value: address, label: "Copy \(name) Address")
        }
    }
}

// MARK: - Raw seed

struct ImportSeedStep: View {
    @Bindable var model: OnboardingModel
    let compact: Bool

    @State private var ownVisibility = false
    private let visibility: Binding<Bool>?
    @State private var secretFields = SecretFieldGroup()
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.staticRendering) private var staticRendering

    /// `isVisible` is for tests; nil keeps the eye button's state here.
    init(model: OnboardingModel, compact: Bool, isVisible: Binding<Bool>? = nil) {
        self.model = model
        self.compact = compact
        visibility = isVisible
    }

    private var isVisible: Bool {
        get { visibility?.wrappedValue ?? ownVisibility }
        nonmutating set {
            if let visibility { visibility.wrappedValue = newValue } else { ownVisibility = newValue }
        }
    }

    private var secretName: String {
        model.seedEcosystem == .substrate ? "Seed" : "Private key"
    }

    var body: some View {
        StepScaffold(
            title: "Import a Raw Seed",
            subtitle: "Choose the network and enter its 32-byte seed or private key as 64 hexadecimal characters.",
            compact: compact
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Account type", selection: $model.seedEcosystem) {
                    ForEach([Ecosystem.substrate, .evm, .solana], id: \.self) { ecosystem in
                        Text(ecosystem.displayName).tag(ecosystem)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
                .accessibilityLabel("Account type")

                VStack(alignment: .leading, spacing: 6) {
                    Text(secretName).font(.callout.weight(.medium))
                    HStack(spacing: 6) {
                        // The secure field is the only editor, shown or not:
                        // it accepts paste but no copy, and no text service
                        // or input method sees the hex.
                        SecureField("0x…", text: $model.seedHex)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .autocorrectionDisabled()
                            .accessibilityLabel(secretName)
                        Button {
                            isVisible.toggle()
                        } label: {
                            Image(systemName: isVisible ? "eye.slash" : "eye")
                        }
                        .help(isVisible ? "Hide" : "Show")
                        .accessibilityLabel(isVisible ? "Hide \(secretName.lowercased())" : "Show \(secretName.lowercased())")
                    }
                    if isVisible, !model.seedHex.isEmpty {
                        RevealedSecretText(name: secretName, value: model.seedHex)
                    }
                    if !model.seedHex.isEmpty, !model.isSeedValid {
                        InlineMessage("Enter exactly 64 hexadecimal characters (0–9, a–f), with or without 0x.", kind: .error)
                    }
                }
                if model.seedEcosystem == .substrate {
                    DerivationOptionsForm(options: $model.derivation, showsEVM: false)
                }
                ScreenSharingHint()
                if let error = model.errorMessage {
                    InlineMessage(error, kind: .error)
                }
            }
        } footer: {
            StepBackButtons(model: model)
            Spacer()
            StepProgress(isWorking: model.isWorking)
            Button("Continue") {
                secretFields.finishComposition()
                let request = model.continueRequest()
                Task { await model.continueImport(request) }
            }
            .brandProminentButton()
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canContinueImport)
        }
        .environment(\.secretFieldGroup, secretFields)
        .background(CaptureProtection(isActive: !staticRendering))
        .onAppear {
            secretFields.onCompositionStart = { [weak model] in model?.invalidatePendingConfirmation() }
        }
        .onChange(of: controlActiveState) { _, state in
            if state != .key, !staticRendering { isVisible = false }
        }
    }
}

/// The import steps keep their window out of screenshots and screen
/// sharing, but not every recorder honours that, so the user is told.
struct ScreenSharingHint: View {
    var body: some View {
        Label("Stop any screen sharing or recording before you type these.", systemImage: "eye.slash")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// A revealed secret as read-only text: it cannot be edited, selected or
/// copied. It is an AppKit label, so what it shows can be checked.
struct RevealedSecretText: View {
    let name: String
    let value: String

    var body: some View {
        RevealedSecretLabel(name: name, value: value)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), shown")
            .accessibilityValue(Text(value).speechSpellsOutCharacters())
    }
}

/// A wrapping, non-selectable label in the monospaced callout font.
struct RevealedSecretLabel: NSViewRepresentable {
    let name: String
    let value: String

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: value)
        label.isEditable = false
        label.isSelectable = false
        label.allowsEditingTextAttributes = false
        label.drawsBackground = false
        label.lineBreakMode = .byCharWrapping
        label.font = .monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    func updateNSView(_ label: NSTextField, context: Context) {
        if label.stringValue != value { label.stringValue = value }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView label: NSTextField, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 420
        let height = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 18
        return CGSize(width: width, height: ceil(height))
    }
}

// MARK: - JSON backup

struct ImportJSONStep: View {
    @Bindable var model: OnboardingModel
    let compact: Bool

    @State private var isChoosingFile = false
    @State private var isTargeted = false

    var body: some View {
        StepScaffold(
            title: "Import a JSON Backup",
            subtitle: "Choose the keystore file exported from Polkadot.js or Fearless and enter the password it was exported with.",
            compact: compact
        ) {
            VStack(alignment: .leading, spacing: 14) {
                dropZone
                VStack(alignment: .leading, spacing: 6) {
                    Text("Backup password").font(.callout.weight(.medium))
                    SecureField("The password of the backup file", text: $model.jsonPassword)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 360)
                        .onSubmit { Task { await model.continueImport() } }
                        .accessibilityLabel("Backup password")
                    Text("This is not your app password.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let error = model.errorMessage {
                    InlineMessage(error, kind: .error)
                }
            }
        } footer: {
            StepBackButtons(model: model)
            Spacer()
            StepProgress(isWorking: model.isWorking)
            Button("Continue") { Task { await model.continueImport() } }
                .brandProminentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canContinueImport)
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { model.loadJSON(from: url) }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            if let name = model.jsonFileName {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(BrandColor.accent)
                Text(name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Button("Choose Another File…") { isChoosingFile = true }
                    .controlSize(.small)
            } else {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                Text("Drop a .json backup here")
                    .font(.callout.weight(.medium))
                Button("Choose File…") { isChoosingFile = true }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isTargeted ? BrandColor.accent.opacity(0.10) : Color.primary.opacity(0.03))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isTargeted ? BrandColor.accent : Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        }
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            JSONDrop.handle(providers) { url in model.loadJSON(from: url) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.jsonFileName.map { "Backup file \($0)" } ?? "Backup file drop area")
    }
}

// MARK: - Watch-only

struct WatchOnlyStep: View {
    @Bindable var model: OnboardingModel
    let compact: Bool

    var body: some View {
        StepScaffold(
            title: "Watch an Address",
            subtitle: "A watch-only wallet shows balances and history of an address. It holds no keys, so it cannot send.",
            compact: compact
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Polkadot-ecosystem address").font(.callout.weight(.medium))
                    TextField("Polkadot, Kusama or another Substrate address", text: $model.watchSubstrateAddress)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .accessibilityLabel("Polkadot-ecosystem address")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ethereum address").font(.callout.weight(.medium))
                    TextField("0x…", text: $model.watchEVMAddress)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .accessibilityLabel("Ethereum address")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Solana address").font(.callout.weight(.medium))
                    TextField("Base58 address", text: $model.watchSolanaAddress)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .autocorrectionDisabled()
                        .accessibilityLabel("Solana address")
                }
                Text("Enter at least one address.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let error = model.errorMessage {
                    InlineMessage(error, kind: .error)
                }
            }
        } footer: {
            StepBackButtons(model: model)
            Spacer()
            StepProgress(isWorking: model.isWorking)
            Button("Continue") { Task { await model.continueImport() } }
                .brandProminentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canContinueImport)
        }
    }
}

// MARK: - Name and confirm

struct ConfirmStep: View {
    @Bindable var model: OnboardingModel
    let compact: Bool

    @FocusState private var nameFocused: Bool

    private var actionTitle: String {
        switch model.path {
        case .create?: return model.createBackup == .encryptedFile ? "Create Wallet and Back Up" : "Create Wallet"
        case .watchOnly?: return "Add Wallet"
        default: return "Import Wallet"
        }
    }

    var body: some View {
        StepScaffold(
            title: "Name Your Wallet",
            subtitle: "Check the addresses, then give the wallet a name you will recognise. You can rename it later in Settings.",
            compact: compact
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Wallet name").font(.callout.weight(.medium))
                    TextField("My Wallet", text: $model.walletName)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 360)
                        .focused($nameFocused)
                        .onSubmit { Task { await model.finish() } }
                        .accessibilityLabel("Wallet name")
                }
                if !model.accountChoices.isEmpty {
                    AccountChoiceList(model: model)
                }
                if let preview = model.addressPreview {
                    AddressPreviewCard(preview: preview)
                }
                if let key = model.confirmedNexusKey {
                    LabeledContent("SORA Nexus signing key", value: key.title)
                    if key.isPostQuantum {
                        InlineMessage(NexusKeyAlgorithm.localWarning, kind: .warning, boxed: true)
                    } else if key == .secp256k1 {
                        Text(key.explanation).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if model.path == .create, model.createBackup == .encryptedFile {
                    Text("Next, choose your recovery methods and save the encrypted file.")
                } else if model.path == .create, !model.backupVerified {
                    InlineMessage("After creating this wallet, open Settings → Wallets to save an encrypted backup or verify the recovery phrase.", kind: .warning, boxed: true)
                }
                if let error = model.errorMessage {
                    InlineMessage(error, kind: .error)
                }
            }
        } footer: {
            StepBackButtons(model: model)
            Spacer()
            StepProgress(isWorking: model.isWorking)
            Button(actionTitle) { Task { await model.finish() } }
                .brandProminentButton()
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canFinish)
        }
        .onAppear { nameFocused = true }
    }
}

/// Review L8: earlier Fearless browser extensions read a non-ASCII
/// derivation password differently, so the phrase opens more than one
/// Polkadot account. The current rule is listed first and preselected.
struct AccountChoiceList: View {
    let model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose your Polkadot account")
                .font(.callout.weight(.medium))
            Text("Earlier Fearless browser extensions read this password differently, so the phrase opens more than one account. Choose the one that holds your funds.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(model.accountChoices, id: \.passwordRule) { candidate in
                choice(candidate)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Choose your Polkadot account")
    }

    private func choice(_ candidate: WalletImportCandidate) -> some View {
        let selected = model.selectedPasswordRule == candidate.passwordRule
        return Button {
            model.chooseAccount(candidate.passwordRule)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.body)
                    .foregroundStyle(selected ? AnyShapeStyle(BrandColor.accent) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.passwordRule.title).font(.callout.weight(.semibold))
                    Text(candidate.passwordRule.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let substrate = candidate.preview.substrate {
                        Text(AddressFormat.grouped(substrate))
                            .font(.system(.caption, design: .monospaced))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(BrandColor.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? AnyShapeStyle(BrandColor.accent) : AnyShapeStyle(Color.primary.opacity(0.10)), lineWidth: selected ? 1.5 : 0.5)
        )
        .disabled(model.isWorking)
        .accessibilityLabel(candidate.passwordRule.title)
        .accessibilityValue(candidate.preview.substrate.map { AddressFormat.grouped($0) } ?? "")
        .accessibilityHint(candidate.passwordRule.detail)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The Add Wallet sheet over the main window.
struct AddWalletSheet: View {
    let model: OnboardingModel
    let onCancel: () -> Void

    var body: some View {
        OnboardingStepView(model: model, compact: true, onCancel: onCancel)
            .frame(width: 680, height: 600)
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                JSONDrop.handle(providers) { url in
                    Task {
                        if model.step == .welcome { await model.choose(.importJSON) }
                        if model.step == .importJSON { model.loadJSON(from: url) }
                    }
                }
            }
    }
}
