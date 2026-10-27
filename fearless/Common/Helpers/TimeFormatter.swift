import Foundation

enum TimeFormatter {
    static func minutesSecondsString(from seconds: Int) -> String {
        let remainingSeconds = seconds % 60
        let minutes = seconds / 60
        return String(format: "%02lld:%02lld", minutes, remainingSeconds)
    }
}
