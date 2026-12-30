import Foundation
import UIKit
import SSFModels

struct WalletConnectProposalViewModel {
    let indexPath: IndexPath?
    let cells: [WalletConnectProposalCellModel]
    let expiryDate: String?
    var review: WalletConnectPermissionReview?

    lazy var selectedWalletIds: [String]? = {
        let metaIds = cells.compactMap {
            switch $0 {
            case let .wallet(viewModel):
                return viewModel.isSelected ? viewModel.metaId : nil
            default:
                return nil
            }
        }
        return metaIds.isNotEmpty ? metaIds : nil
    }()
}

enum WalletConnectProposalCellModel {
    case dAppInfo(DetailsViewModel)
    case requiredNetworks(DetailsViewModel)
    case optionalNetworks(DetailsViewModel)
    case requiredExpandable(ExpandableViewModel)
    case optionalExpandable(ExpandableViewModel)
    case wallet(WalletViewModel)

    init?(requiredNetworksViewModel: DetailsViewModel?) {
        guard let viewModel = requiredNetworksViewModel else {
            return nil
        }
        self = .requiredNetworks(viewModel)
    }

    init?(requiredExpandableViewModel: ExpandableViewModel?) {
        guard let viewModel = requiredExpandableViewModel else {
            return nil
        }
        self = .requiredExpandable(viewModel)
    }

    init?(optionalNetworksCaseViewModel: DetailsViewModel?) {
        guard let viewModel = optionalNetworksCaseViewModel else {
            return nil
        }
        self = .optionalNetworks(viewModel)
    }

    init?(optionalNetworkExpadableViewModel: ExpandableViewModel?) {
        guard let viewModel = optionalNetworkExpadableViewModel else {
            return nil
        }
        self = .optionalExpandable(viewModel)
    }

    struct DetailsViewModel {
        let title: String
        let subtitle: String
        let icon: ImageViewModelProtocol?
    }

    struct ExpandableViewModel {
        let cellTitle: String
        let chain: String
        let methods: String
        let events: String
        let isExpanded: Bool
        var scope: String?

        func toggle() -> Self {
            ExpandableViewModel(
                cellTitle: cellTitle,
                chain: chain,
                methods: methods,
                events: events,
                isExpanded: !isExpanded,
                scope: scope
            )
        }
    }

    struct WalletViewModel {
        let metaId: String
        let walletName: String
        let isSelected: Bool

        func toggle() -> Self {
            WalletViewModel(
                metaId: metaId,
                walletName: walletName,
                isSelected: !isSelected
            )
        }
    }
}

extension WalletConnectProposalViewModel {
    func preservingWalletSelection(from previous: WalletConnectProposalViewModel?) -> WalletConnectProposalViewModel {
        guard let previous = previous else { return self }
        let selectedIds = Set(previous.cells.compactMap { cell -> String? in
            guard case let .wallet(wallet) = cell, wallet.isSelected else { return nil }
            return wallet.metaId
        })
        let updatedCells = cells.map { cell -> WalletConnectProposalCellModel in
            guard case let .wallet(wallet) = cell else { return cell }
            return .wallet(.init(
                metaId: wallet.metaId,
                walletName: wallet.walletName,
                isSelected: selectedIds.contains(wallet.metaId)
            ))
        }
        return WalletConnectProposalViewModel(indexPath: indexPath, cells: updatedCells, expiryDate: expiryDate)
    }
}
