import SnapKit
import SoraFoundation
import SSFModels
import SSFQRService
import UIKit

/// The Send tab: say who gets the money, pick a coin the wallet holds, and the send form opens with both filled in.
/// Amount, fee, checks and signing all stay in that form.
final class SendHomeViewController: UIViewController, HiddableBarWhenPushed, ScrollsToTop {
    let header = SendHomeHeaderView()
    let tableView = UITableView(frame: .zero, style: .plain)
    let noteView = SendHomeNoteView()
    private let background = FWSunlitBackgroundView()

    private var wallet: MetaAccountModel
    private let store: SendHomeStoreProtocol
    private let router: SendHomeRouterProtocol
    private let accepts: (String, ChainModel) -> Bool
    private let offersNetworkTransfers: Bool
    private let factory: SendHomeViewModelFactory
    private let pasteboard: PasteboardStringAccessing
    private let rise = FWListRise()

    private var snapshot: SendHomeSnapshot?
    private var coins: [SendHomeCoin] = []
    private var hasFailed = false
    private(set) var recipient = SendHomeRecipient.none
    private var query = ""
    private var shown: SendHomeViewModel?
    /// Answers for the current address. Balances refresh often, and the address rarely changes between two of them.
    private var acceptance: (address: String, answers: [ChainModel.Id: Bool]) = ("", [:])

    init(
        wallet: MetaAccountModel,
        store: SendHomeStoreProtocol,
        router: SendHomeRouterProtocol,
        accepts: @escaping (String, ChainModel) -> Bool,
        offersNetworkTransfers: Bool,
        factory: SendHomeViewModelFactory = SendHomeViewModelFactory(),
        pasteboard: PasteboardStringAccessing = UIPasteboard.general,
        localizationManager: LocalizationManagerProtocol?
    ) {
        self.wallet = wallet
        self.store = store
        self.router = router
        self.accepts = accepts
        self.offersNetworkTransfers = offersNetworkTransfers
        self.factory = factory
        self.pasteboard = pasteboard
        super.init(nibName: nil, bundle: nil)
        self.localizationManager = localizationManager
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureTable()
        configureHeader()
        store.onUpdate = { [weak self] in self?.receive($0) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChange),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil
        )
        applyLocalization()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        store.resume()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        store.suspend()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutHeader()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory, isViewLoaded {
            applyLocalization()
        }
    }

    func scrollToTop() {
        tableView.setContentOffset(CGPoint(x: 0, y: -tableView.adjustedContentInset.top), animated: true)
    }

    // MARK: - State

    private func receive(_ result: Result<SendHomeSnapshot, Error>) {
        switch result {
        case let .success(snapshot):
            hasFailed = false
            wallet = snapshot.wallet
            self.snapshot = snapshot
            coins = factory.coins(from: snapshot, locale: selectedLocale)
            // A contact that was changed or deleted meanwhile is no longer that contact.
            if let contact = recipient.contact, !snapshot.contacts.contains(contact) {
                recipient = SendHomeRecipient(address: recipient.address)
            }
        case let .failure(error):
            // Rows read earlier are better than an error in their place.
            hasFailed = snapshot == nil
            Logger.shared.error("Send home could not read the wallet: \(error)")
        }
        render()
    }

    private func setRecipient(_ newRecipient: SendHomeRecipient) {
        guard newRecipient != recipient else { return }
        recipient = newRecipient
        // The search belonged to another list.
        query = ""
        header.searchField.text = nil
        render()
    }

    private func render() {
        let model = snapshot.map {
            factory.viewModel(
                coins: coins, snapshot: $0, recipient: recipient, query: query, accepts: cachedAccepts
            )
        }
        shown = model
        header.recipientView.show(
            recipient: recipient, status: model?.recipientStatus ?? .empty, locale: selectedLocale
        )
        let contacts = snapshot?.contacts ?? []
        header.contactsView.isHidden = contacts.isEmpty
        header.contactsView.show(
            contacts, networkNames: networkNames(), selected: recipient.contact, locale: selectedLocale
        )
        let placeholder = model == nil ? (hasFailed ? .failed : .loading) : model?.placeholder
        let note = unsendableNote(model)
        header.show(model, placeholder: placeholder, note: note, locale: selectedLocale)
        noteView.show(placeholder == .noCoins ? nil : note, locale: selectedLocale)
        tableView.reloadData()
        layoutHeader()
    }

    private func unsendableNote(_ model: SendHomeViewModel?) -> String? {
        guard let names = model?.unsendable, !names.isEmpty else { return nil }
        return String(
            format: PortfolioStrings.text("send.home.cannot_send", locale: selectedLocale), locale: selectedLocale,
            SendHomeViewModelFactory.list(names, locale: selectedLocale)
        )
    }

    private func networkNames() -> [String: String] {
        Dictionary(
            (snapshot?.chainAssets ?? []).map { ($0.chain.chainId, $0.chain.name) }, uniquingKeysWith: { first, _ in first }
        )
    }

    private func cachedAccepts(_ address: String, _ chain: ChainModel) -> Bool {
        if acceptance.address != address { acceptance = (address, [:]) }
        if let answer = acceptance.answers[chain.chainId] { return answer }
        let answer = accepts(address, chain)
        acceptance.answers[chain.chainId] = answer
        return answer
    }

    // MARK: - Actions

    private func paste() {
        // Every read may ask for permission, so the clipboard is read once.
        guard let copied = pasteboard.string else {
            // Text that is there but was not handed over: the person answered "Don't Allow Paste".
            if !pasteboard.hasStrings { showMessage("send.home.clipboard_empty") }
            return
        }
        let text = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showMessage("send.home.clipboard_empty")
            return
        }
        view.endEditing(true)
        take(text)
    }

    /// A pasted or scanned address. A TON payment link that can't be paid as it asks is refused with the reason.
    private func take(_ text: String) {
        do {
            _ = try TonPaymentLink(text)
        } catch {
            let refusal = (error as? ErrorContentConvertible)?.toErrorContent(for: selectedLocale)
            router.showMessage(refusal?.message ?? "", from: self, locale: selectedLocale)
            return
        }
        setRecipient(SendHomeRecipient(address: WalletAddressQRMatcher.address(in: text) ?? text))
    }

    private func openSend(_ coin: SendHomeCoin) {
        view.endEditing(true)
        router.showSend(
            from: self, wallet: wallet,
            initialData: recipient.isEmpty ? .chainAsset(coin.chainAsset) :
                .transfer(coin.chainAsset, recipient: recipient.sendText)
        )
    }

    private func handle(_ placeholder: SendHomePlaceholder) {
        switch placeholder {
        case .failed:
            hasFailed = false
            render()
            store.resume()
        case .noCoins:
            router.showReceivePicker(from: self, wallet: wallet, output: self)
        case .noCoinsForRecipient:
            setRecipient(.none)
        case .loading, .noSearchResults:
            break
        }
    }

    private func showMessage(_ key: String) {
        router.showMessage(PortfolioStrings.text(key, locale: selectedLocale), from: self, locale: selectedLocale)
    }

    // MARK: - Layout

    private func configureTable() {
        view.backgroundColor = FWSunlit.Palette.background
        view.addSubview(background)
        view.addSubview(tableView)
        background.snp.makeConstraints { $0.edges.equalToSuperview() }
        tableView.snp.makeConstraints { make in
            make.top.bottom.equalToSuperview()
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 84
        tableView.sectionHeaderTopPadding = 0
        tableView.keyboardDismissMode = .onDrag
        tableView.dataSource = self
        tableView.delegate = self
        tableView.accessibilityIdentifier = "sendHome.coins"
        // Without rows a table reads as one element, which would hide the address field and its buttons from VoiceOver.
        tableView.isAccessibilityElement = false
        tableView.register(SendHomeCoinCell.self, forCellReuseIdentifier: SendHomeCoinCell.reuseIdentifier)
        tableView.tableHeaderView = header
        tableView.tableFooterView = noteView
    }

    private func configureHeader() {
        header.networkTransfersButton.isHidden = !offersNetworkTransfers
        header.networkTransfersButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            router.showNetworkTransfers(from: self, wallet: wallet)
        }, for: .touchUpInside)
        header.recipientView.onAddressChange = { [weak self] in self?.setRecipient(SendHomeRecipient(address: $0)) }
        header.recipientView.onStatusChange = { [weak self] in self?.layoutHeader() }
        header.recipientView.onPaste = { [weak self] in self?.paste() }
        header.recipientView.onScan = { [weak self] in
            guard let self else { return }
            view.endEditing(true)
            router.showScanner(from: self, output: self)
        }
        header.contactsView.onSelect = { [weak self] contact in
            guard let self else { return }
            view.endEditing(true)
            setRecipient(recipient.contact == contact ? .none : SendHomeRecipient(contact: contact))
        }
        header.onQueryChange = { [weak self] in
            self?.query = $0
            self?.render()
        }
        header.placeholderView.onAction = { [weak self] in self?.handle($0) }
    }

    /// A table header or footer keeps the height it was given, so both are measured again when their content changes.
    private func layoutHeader() {
        fit(header) { tableView.tableHeaderView = header }
        fit(noteView) { tableView.tableFooterView = noteView }
    }

    private func fit(_ view: UIView, apply: () -> Void) {
        let width = tableView.bounds.width
        guard width > 0 else { return }
        // How many lines a text wraps to is known only once its label has its width.
        view.frame.size.width = width
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let height = view.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        guard abs(view.frame.height - height) > 0.5 else { return }
        view.frame.size.height = height
        apply()
    }

    @objc private func keyboardWillChange(_ notification: Notification) {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              view.window != nil else { return }
        let covered = view.bounds.maxY - view.convert(frame, from: nil).minY
        let inset = max(0, covered - view.safeAreaInsets.bottom)
        tableView.contentInset.bottom = inset
        tableView.verticalScrollIndicatorInsets.bottom = inset
    }
}

// MARK: - Coins

extension SendHomeViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        shown?.coins.count ?? 0
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: SendHomeCoinCell.reuseIdentifier, for: indexPath)
        if let coin = shown?.coins[safe: indexPath.row] {
            (cell as? SendHomeCoinCell)?.bind(coin, locale: selectedLocale)
        }
        return cell
    }

    func tableView(_: UITableView, willDisplay cell: UITableViewCell, forRowAt _: IndexPath) {
        rise.cellWillAppear(cell)
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard let coin = shown?.coins[safe: indexPath.row] else { return }
        openSend(coin)
    }
}

// MARK: - Scanner and Receive

extension SendHomeViewController: ScanQRModuleOutput {
    func didFinishWith(scanType: QRMatcherType) {
        switch scanType {
        case let .qrInfo(.cex(info)):
            take(info.address)
        case let .qrInfo(info):
            // A SORA payment code names its own coin and amount.
            router.showSend(from: self, wallet: wallet, initialData: SendFlowInitialData(qrInfoType: info))
        case .walletConnect:
            showMessage("send.home.not_an_address")
        }
    }
}

extension SendHomeViewController: SelectAssetModuleOutput {
    func assetSelection(didCompleteWith chainAsset: ChainAsset?, contextTag _: Int?) {
        guard let chainAsset else { return }
        router.showReceive(from: self, wallet: wallet, chainAsset: chainAsset)
    }
}

extension SendHomeViewController: Localizable {
    func applyLocalization() {
        guard isViewLoaded else { return }
        header.localize(selectedLocale)
        if let snapshot { coins = factory.coins(from: snapshot, locale: selectedLocale) }
        render()
    }
}
