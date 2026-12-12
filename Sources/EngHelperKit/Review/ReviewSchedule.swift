import Foundation

/// The daily review times (README: three a day, 09:00 / 14:00 / 20:00;
/// configurable later, constants for now) and the pure math of "when
/// is the next one" — testable without any notification framework.
public struct ReviewSchedule: Equatable, Sendable {
    public static let defaultHours = [9, 14, 20]

    public let hours: [Int]

    /// Hours outside 0...23 are dropped; an empty result falls back to
    /// the defaults, so `nextTime` always has a real slot to aim at.
    public init(hours: [Int] = ReviewSchedule.defaultHours) {
        let valid = hours.filter { (0...23).contains($0) }.sorted()
        self.hours = valid.isEmpty ? ReviewSchedule.defaultHours : valid
    }

    /// The first scheduled time strictly after `date`: the next slot
    /// today, or the first slot tomorrow once today's are all past.
    public func nextTime(after date: Date, calendar: Calendar = .current) -> Date {
        for dayOffset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: date) else {
                continue
            }
            for hour in hours {
                var components = calendar.dateComponents([.year, .month, .day], from: day)
                components.hour = hour
                components.minute = 0
                components.second = 0
                if let slot = calendar.date(from: components), slot > date {
                    return slot
                }
            }
        }
        // Unreachable with a sane calendar; fall back to "in a day".
        return date.addingTimeInterval(24 * 60 * 60)
    }
}
