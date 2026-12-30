import Foundation
import HermesKit
import SwiftUI

/// The days iPhone's drawer groups sessions under. On both platforms, so it's tested on the Mac.
enum PhoneSessionDay: CaseIterable {
    case today, yesterday, week, older

    var title: LocalizedStringKey {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .week: "Last 7 days"
        case .older: "Older"
        }
    }

    static func of(_ date: Date?, now: Date = .now, calendar: Calendar = .current) -> Self {
        // Made a moment ago and not listed by the gateway yet.
        guard let date else { return .today }
        let days =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
            ).day ?? 0
        return days <= 0 ? .today : days == 1 ? .yesterday : days < 7 ? .week : .older
    }

    /// The days that have any, each with its sessions in the order they came.
    static func group(
        _ rows: [SessionRow], now: Date = .now, calendar: Calendar = .current
    ) -> [(day: Self, rows: [SessionRow])] {
        let days = Dictionary(grouping: rows) { of($0.lastActive, now: now, calendar: calendar) }
        return allCases.compactMap { day in days[day].map { (day, $0) } }
    }
}
