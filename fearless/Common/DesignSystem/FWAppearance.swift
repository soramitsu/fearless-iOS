import Foundation

enum FWAppearance {
    /// A build-time rollback changes presentation only; startup and wallet routes stay shared.
    static var welcomeRestyled: Bool {
        Bundle.main.object(forInfoDictionaryKey: "FWRestyleWelcome") as? String == "YES"
    }
}
