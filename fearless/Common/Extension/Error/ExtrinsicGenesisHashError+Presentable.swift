import Foundation
import enum SSFExtrinsicKit.ExtrinsicGenesisHashError

/// A node that does not serve the chain the wallet selected is refused before anything is signed.
/// The user cannot fix the catalog, so the alert points at the node.
extension ExtrinsicGenesisHashError: ErrorContentConvertible {
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        ErrorContent(
            title: R.string.localizable
                .networkIssueNodeUnavailable(preferredLanguages: locale?.rLanguages),
            message: R.string.localizable
                .networkIssueNodeWrongNetwork(preferredLanguages: locale?.rLanguages)
        )
    }
}
