import Foundation

/// History source chosen for SORA 2 on this Mac.
public enum SoraHistoryProvider: String, Codable, Sendable {
    case pi
    case soraMetrics

    private static let preferenceKey = "fearless.sora.historyProvider"

    public static func preferred(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .pi
    }

    public func save(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }
}
