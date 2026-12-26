import Foundation

enum AnalyticsPeriod: CaseIterable, Equatable {
    case week
    case month
    case year
    case all
}

extension AnalyticsPeriod {
    static let `default` = AnalyticsPeriod.week

    func title(for locale: Locale) -> String {
        switch self {
        case .week:
            return R.string.localizable
                .stakingAnalyticsPeriod7d(preferredLanguages: locale.rLanguages).uppercased()
        case .month:
            return R.string.localizable
                .stakingAnalyticsPeriod30d(preferredLanguages: locale.rLanguages).uppercased()
        case .year:
            return R.string.localizable
                .stakingAnalyticsPeriod1y(preferredLanguages: locale.rLanguages).uppercased()
        case .all:
            return R.string.localizable
                .stakingAnalyticsPeriodAll(preferredLanguages: locale.rLanguages).uppercased()
        }
    }

    func chartBarsCount(startDate: Date, endDate: Date, calendar: Calendar) -> Int {
        switch self {
        case .week:
            return 7
        case .month:
            return 30
        case .year:
            return 12
        case .all:
            guard startDate <= endDate,
                  let startMonth = calendar.dateInterval(of: .month, for: startDate)?.start,
                  let endMonth = calendar.dateInterval(of: .month, for: endDate)?.start else {
                return 0
            }
            let components = calendar.dateComponents([.month], from: startMonth, to: endMonth)
            return max(0, (components.month ?? 0) + 1)
        }
    }

    func xAxisValues(dateRange: (Date, Date), locale: Locale) -> [String] {
        let template: String = {
            switch self {
            case .week, .month:
                return "MMM dd"
            case .year, .all:
                return "MMM yyyy"
            }
        }()
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = template
        dateFormatter.locale = locale

        let firstDate = dateRange.0
        let lastDate = dateRange.1
        let middleTimestamp = (firstDate.timeIntervalSince1970 + lastDate.timeIntervalSince1970) / 2
        let middleDate = Date(timeIntervalSince1970: middleTimestamp)

        return [
            dateFormatter.string(from: firstDate),
            dateFormatter.string(from: middleDate),
            dateFormatter.string(from: lastDate)
        ]
    }
}

extension AnalyticsPeriod {
    func dateRangeTillNow(startDate: Date, endDate _: Date, calendar: Calendar) -> (Date, Date) {
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let currentMonth = calendar.dateInterval(of: .month, for: now)!
        switch self {
        case .week, .month:
            let daysBack = self == .week ? 6 : 29
            let firstDay = calendar.date(byAdding: .day, value: -daysBack, to: startOfToday)!
            let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfToday)!
            return (firstDay, nextDay.addingTimeInterval(-1))
        case .year:
            let firstMonth = calendar.date(byAdding: .month, value: -11, to: currentMonth.start)!
            return (firstMonth, currentMonth.end.addingTimeInterval(-1))
        case .all:
            let firstMonth = calendar.dateInterval(of: .month, for: startDate)!.start
            return (min(firstMonth, currentMonth.start), currentMonth.end.addingTimeInterval(-1))
        }
    }
}
