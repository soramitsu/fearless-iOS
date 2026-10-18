import Foundation

/// Owned by one Send form on the UI thread. A receipt belongs to one Continue tap;
/// changing its inputs or leaving the form revokes every retained continuation.
/// The original settings lease is passed into confirmation, never recaptured there.
final class SolanaSendFormScope {
    let selection: SelectedWalletAuthority.Lease
    private var active = true
    private var receipt: UUID?
    private var awaitingAddress = false

    init(selection: SelectedWalletAuthority.Lease) {
        self.selection = selection
    }

    func begin() -> UUID? {
        invalidate()
        guard active, selection.isCurrent else { return nil }
        let next = UUID()
        receipt = next
        awaitingAddress = true
        return next
    }

    func isCurrent(_ candidate: UUID) -> Bool {
        active && receipt == candidate && selection.isCurrent
    }

    func acceptAddress(_ candidate: UUID) -> Bool {
        guard isCurrent(candidate), awaitingAddress else { return false }
        awaitingAddress = false
        return true
    }

    func consume(_ candidate: UUID) -> Bool {
        guard isCurrent(candidate), !awaitingAddress else { return false }
        invalidate()
        return true
    }

    func invalidate() {
        receipt = nil
        awaitingAddress = false
    }

    func suspend() {
        active = false
        invalidate()
    }
}
