import UIKit
import SoraUI
import SoraFoundation

typealias ModalPickerSelectionCallback = (Int) -> Void

protocol ModalPickerViewControllerDelegate: AnyObject {
    func modalPickerDidSelectModelAtIndex(_ index: Int, context: AnyObject?)
    func modalPickerDidCancel(context: AnyObject?)
    func modalPickerDidSelectAction(context: AnyObject?)
}

extension ModalPickerViewControllerDelegate {
    func modalPickerDidCancel(context _: AnyObject?) {}
    func modalPickerDidSelectAction(context _: AnyObject?) {}
}

enum ModalPickerViewAction {
    case none
    case add
}

class ModalPickerViewController<C: UITableViewCell & ModalPickerCellProtocol, T>: UIViewController,
    ModalViewProtocol,
    UITableViewDelegate,
    UITableViewDataSource where T == C.Model {
    @IBOutlet private var headerView: ImageWithTitleView!
    @IBOutlet private var headerBackgroundView: BorderedContainerView!
    @IBOutlet private var headerHeightConstraint: NSLayoutConstraint!
    @IBOutlet private var tableView: UITableView!

    var selectionCallback: ModalPickerSelectionCallback?
    var localizedTitle: LocalizableResource<String>?

    var icon: UIImage?
    var actionType: ModalPickerViewAction = .none

    var cellNib: UINib?
    var cellHeight: CGFloat = 55.0
    var footerHeight: CGFloat = 24.0
    var headerHeight: CGFloat = 40.0
    var cellIdentifier: String = "modalPickerCellId"
    var selectedIndex: Int = 0
    var headerBorderType: BorderType = .bottom

    var hasCloseItem: Bool = false
    var allowsSelection: Bool = true
    var showSelection: Bool = true
    var presenterCanDrag: Bool = true
    var hideWhenDidSelected: Bool = true

    var viewModels: [LocalizableResource<T>] = []
    var separatorStyle: UITableViewCell.SeparatorStyle = .none
    var separatorColor: UIColor?
    var separatorInset: UIEdgeInsets = .zero

    weak var delegate: ModalPickerViewControllerDelegate?
    weak var presenter: ModalPresenterProtocol?

    var context: AnyObject?

    override func viewDidLoad() {
        super.viewDidLoad()

        configure()
        setupLocalization()
    }

    private func configure() {
        if let cellNib = cellNib {
            tableView.register(cellNib, forCellReuseIdentifier: cellIdentifier)
        } else {
            tableView.register(C.self, forCellReuseIdentifier: cellIdentifier)
        }

        tableView.allowsSelection = allowsSelection
        tableView.separatorStyle = separatorStyle
        tableView.separatorInset = separatorInset

        if let separatorColor = separatorColor {
            tableView.separatorColor = separatorColor
        }

        headerHeightConstraint.constant = headerHeight

        if let icon = icon {
            headerView.iconImage = icon
        } else {
            headerView.spacingBetweenLabelAndIcon = 0
        }

        switch actionType {
        case .add:
            configureAddAction()
        default:
            break
        }

        if hasCloseItem {
            centerHeader()
            configureCloseItem()
        }

        headerBackgroundView.borderType = headerBorderType
    }

    private func setupLocalization() {
        let locale = localizationManager?.selectedLocale ?? Locale.current
        headerView.title = localizedTitle?.value(for: locale)
    }

    private func configureAddAction() {
        let addButton = RoundedButton()
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.roundedBackgroundView?.shadowOpacity = 0.0
        addButton.roundedBackgroundView?.fillColor = .clear
        addButton.roundedBackgroundView?.highlightedFillColor = .clear
        addButton.changesContentOpacityWhenHighlighted = true
        addButton.imageWithTitleView?.spacingBetweenLabelAndIcon = 0.0
        addButton.contentInsets = UIEdgeInsets(top: 20.0, left: 20.0, bottom: 20.0, right: 20.0)
        addButton.imageWithTitleView?.iconImage = R.image.iconSmallAdd()

        headerBackgroundView.addSubview(addButton)

        addButton.trailingAnchor.constraint(equalTo: headerBackgroundView.trailingAnchor).isActive = true
        addButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor).isActive = true

        addButton.addTarget(self, action: #selector(handleAction), for: .touchUpInside)
    }

    private func centerHeader() {
        headerView.trailingAnchor.constraint(
            equalTo: headerBackgroundView.trailingAnchor,
            constant: -16.0
        ).isActive = true
    }

    private func configureCloseItem() {
        let closeButton = RoundedButton()
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.roundedBackgroundView?.shadowOpacity = 0.0
        closeButton.roundedBackgroundView?.fillColor = .clear
        closeButton.roundedBackgroundView?.highlightedFillColor = .clear
        closeButton.changesContentOpacityWhenHighlighted = true
        closeButton.imageWithTitleView?.spacingBetweenLabelAndIcon = 0.0
        closeButton.contentInsets = UIEdgeInsets(top: 20.0, left: 20.0, bottom: 20.0, right: 20.0)
        closeButton.imageWithTitleView?.iconImage = R.image.iconClose()

        headerBackgroundView.addSubview(closeButton)

        closeButton.leadingAnchor.constraint(equalTo: headerBackgroundView.leadingAnchor).isActive = true
        closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor).isActive = true

        closeButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
    }

    // MARK: Table View Delegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard indexPath.section == 0, viewModels.indices.contains(indexPath.row) else { return }

        tableView.deselectRow(at: indexPath, animated: true)

        if var oldCell = tableView.cellForRow(at: IndexPath(row: selectedIndex, section: 0)) as? C {
            oldCell.checkmarked = false
        }

        if var newCell = tableView.cellForRow(at: indexPath) as? C {
            newCell.checkmarked = showSelection
        }

        selectedIndex = indexPath.row

        if hideWhenDidSelected {
            presenter?.hide(view: self, animated: true)
        }
        delegate?.modalPickerDidSelectModelAtIndex(indexPath.row, context: context)

        selectionCallback?(indexPath.row)
    }

    func tableView(_: UITableView, heightForRowAt _: IndexPath) -> CGFloat {
        cellHeight
    }

    // MARK: Table View Data Source

    func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
        viewModels.count
    }

    // swiftlint:disable force_cast
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        var cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath) as! C

        let locale = localizationManager?.selectedLocale ?? Locale.current

        cell.bind(model: viewModels[indexPath.row].value(for: locale))
        cell.checkmarked = (selectedIndex == indexPath.row) && showSelection

        return cell
    }

    // swiftlint:enable force_cast

    @objc private func handleAction() {
        delegate?.modalPickerDidSelectAction(context: context)
        presenter?.hide(view: self, animated: true)
    }

    @objc private func handleClose() {
        presenter?.hide(view: self, animated: true)
    }
}

extension ModalPickerViewController: Localizable {
    func applyLocalization() {
        if isViewLoaded {
            setupLocalization()
            headerView.setNeedsLayout()
            tableView.reloadData()
        }
    }
}

extension ModalPickerViewController: ModalPresenterDelegate, ModalSheetPresenterDelegate {
    func presenterDidHide(_: ModalPresenterProtocol) {
        delegate?.modalPickerDidCancel(context: context)
    }

    func presenterCanDrag(_: ModalPresenterProtocol) -> Bool {
        presenterCanDrag
    }
}
