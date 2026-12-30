import UIKit

/// Displays the exact set of networks behind the wallet dial, including ones still waiting for a connection.
final class WalletNetworkStatusViewController: UITableViewController {
    struct Actions {
        let retry: (String) -> Void
        let nodePicker: (String) -> UIViewController?
    }

    private struct Group {
        let title: String
        let symbol: String
        let color: UIColor
        let ids: [String]
    }

    private let languages: [String]?
    private let actions: Actions?
    private var tracker: FWSyncTracker
    private var groups: [Group] = []

    init(tracker: FWSyncTracker, locale: Locale, actions: Actions? = nil) {
        languages = locale.rLanguages
        self.actions = actions
        self.tracker = tracker
        super.init(style: .insetGrouped)
        title = R.string.localizable.networkStatusTitle(preferredLanguages: languages)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: R.string.localizable.commonDone(preferredLanguages: languages),
            style: .done, target: self, action: #selector(close)
        )
        tableView.backgroundColor = FWSunlit.Palette.background
        tableView.allowsSelection = actions != nil
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 48
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "network")
        reloadGroups()
    }

    @objc private func close() {
        dismiss(animated: true)
    }

    func update(_ tracker: FWSyncTracker) {
        guard self.tracker.connections != tracker.connections else { return }
        self.tracker = tracker
        if isViewLoaded {
            reloadGroups()
        }
    }

    private func reloadGroups() {
        let byState = Dictionary(grouping: tracker.connections, by: { $0.value.state })
        let order: [FWSyncTracker.Connection] = [.unreachable, .connecting, .connected]
        groups = order.compactMap { state in
            guard let networks = byState[state] else { return nil }
            let ids = networks.sorted {
                let order = $0.value.name.localizedStandardCompare($1.value.name)
                return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
            }.map(\.key)
            switch state {
            case .unreachable:
                return Group(
                    title: R.string.localizable.networkStatusUnreachable(preferredLanguages: languages),
                    symbol: "exclamationmark.triangle", color: FWSunlit.Palette.danger, ids: ids
                )
            case .connecting:
                return Group(
                    title: R.string.localizable.networkStatusPending(preferredLanguages: languages),
                    symbol: "clock", color: FWSunlit.Palette.warning, ids: ids
                )
            case .connected:
                return Group(
                    title: R.string.localizable.networkStatusConnected(preferredLanguages: languages),
                    symbol: "checkmark.circle", color: FWSunlit.Palette.success, ids: ids
                )
            }
        }
        tableView.reloadData()
    }

    /// The first section explains the fraction. The remaining sections list the networks counted in it.
    override func numberOfSections(in _: UITableView) -> Int {
        groups.count + 1
    }

    override func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : groups[section - 1].ids.count
    }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard section > 0 else { return nil }
        let group = groups[section - 1]
        return "\(group.title) (\(group.ids.count))"
    }

    override func tableView(_: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        indexPath.section > 0 && actions != nil ? indexPath : nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section > 0, groups.indices.contains(indexPath.section - 1),
              presentedViewController == nil else { return }
        let ids = groups[indexPath.section - 1].ids
        guard ids.indices.contains(indexPath.row), let picker = actions?.nodePicker(ids[indexPath.row]) else { return }
        present(picker, animated: true)
    }

    private func retry(_ id: String) {
        guard tracker.connections[id]?.canRetry == true else { return }
        actions?.retry(id)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "network", for: indexPath)
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.accessibilityCustomActions = nil
        cell.selectionStyle = indexPath.section == 0 ? .none : .default
        var content = cell.defaultContentConfiguration()
        content.textProperties.color = FWSunlit.Palette.textPrimary
        content.textProperties.numberOfLines = 0
        if indexPath.section == 0 {
            let state = FWDialModel.from(tracker: tracker).state
            content.text = R.string.localizable.networkStatusSummary(
                state.done, state.total, preferredLanguages: languages
            )
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            if state.done < state.total {
                content.secondaryText = R.string.localizable.networkStatusStale(preferredLanguages: languages)
                content.secondaryTextProperties.numberOfLines = 0
                content.secondaryTextProperties.color = FWSunlit.Palette.textSecondary
                content.textToSecondaryTextVerticalPadding = 6
            }
            cell.accessibilityValue = nil
        } else {
            let group = groups[indexPath.section - 1]
            let id = group.ids[indexPath.row]
            let network = tracker.connections[id]
            content.text = network?.name
            content.image = UIImage(systemName: group.symbol)
            content.imageProperties.tintColor = group.color
            cell.accessibilityValue = group.title
            if actions != nil {
                content.secondaryText = R.string.localizable.switchNode(preferredLanguages: languages)
                content.secondaryTextProperties.color = FWSunlit.Palette.brandText
                if network?.canRetry != true {
                    cell.accessoryType = .disclosureIndicator
                } else {
                    let title = R.string.localizable.commonRetry(preferredLanguages: languages)
                    let button = UIButton(type: .system, primaryAction: UIAction(title: title) { [weak self] _ in
                        self?.retry(id)
                    })
                    button.tintColor = FWSunlit.Palette.brandText
                    button.sizeToFit()
                    button.frame.size = CGSize(width: max(44, button.bounds.width + 12), height: max(44, button.bounds.height))
                    cell.accessoryView = button
                    cell.accessibilityCustomActions = [UIAccessibilityCustomAction(name: title) { [weak self] _ in
                        self?.retry(id)
                        return true
                    }]
                }
            }
        }
        cell.contentConfiguration = content
        cell.backgroundColor = FWSunlit.Palette.backgroundDeep
        return cell
    }
}
