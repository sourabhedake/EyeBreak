import Foundation

/**
 * @brief Counts for one day.
 */
struct DayTally: Codable, Equatable {
    /// @brief Rests whose stopwatch finished.
    var completed: Int = 0

    /// @brief Rests ended with Skip, Escape, or Contribute.
    var skipped: Int = 0

    /// @brief Rests postponed with Snooze.
    var snoozed: Int = 0

    /**
     * @brief Adds another day's counts.
     * @param other Counts to add.
     * @return The combined tally.
     */
    func adding(_ other: DayTally) -> DayTally {
        DayTally(
            completed: completed + other.completed,
            skipped: skipped + other.skipped,
            snoozed: snoozed + other.snoozed
        )
    }

    /// @brief True when nothing has been recorded.
    var isEmpty: Bool {
        completed == 0 && skipped == 0 && snoozed == 0
    }
}

/**
 * @brief Local daily and weekly break counts.
 *
 * Counts stay in UserDefaults on this Mac. A locked screen does not count.
 * The week follows the calendar the user has set.
 */
final class BreakStats {
    /// @brief How many days of history to keep.
    private static let historyDays = 21

    /// @brief UserDefaults key for the day map.
    private static let storageKey = "breakStatsByDay"

    /// @brief Where the day map is stored.
    private let defaults: UserDefaults

    /// @brief Clock used for "today", so a test can pin the date.
    private let now: () -> Date

    /// @brief Calendar used to decide which days belong to this week.
    private let calendar: Calendar

    /// @brief Turns a day into the stored key.
    private let dayFormatter: DateFormatter

    /**
     * @brief Creates a store.
     * @param defaults Where the day map is written.
     * @param now Clock for today and this week.
     * @param calendar Calendar whose week boundary is used.
     */
    init(
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current
    ) {
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        dayFormatter = formatter
    }

    /**
     * @brief Counts for the calendar day that contains the clock.
     */
    func today() -> DayTally {
        load()[dayKey(now())] ?? DayTally()
    }

    /**
     * @brief Counts for each stored day in the same calendar week as the clock.
     */
    func thisWeek() -> DayTally {
        let today = now()
        return load().reduce(into: DayTally()) { sum, entry in
            guard let day = dayFormatter.date(from: entry.key),
                  calendar.isDate(day, equalTo: today, toGranularity: .weekOfYear) else {
                return
            }
            sum = sum.adding(entry.value)
        }
    }

    /**
     * @brief Records a finished, skipped, or snoozed rest.
     * @param reason How the rest ended. An interrupted rest is ignored.
     */
    func record(_ reason: BreakEndReason) {
        var days = load()
        let key = dayKey(now())
        var tally = days[key] ?? DayTally()
        switch reason {
        case .completed:
            tally.completed += 1
        case .skipped:
            tally.skipped += 1
        case .snoozed:
            tally.snoozed += 1
        case .interrupted:
            return
        }
        days[key] = tally
        store(prune(days, keeping: Self.historyDays))
    }

    /**
     * @brief Menu line for a tally.
     * @param title Leading word, such as "Today".
     * @param tally Counts to describe.
     * @return A single menu line.
     */
    static func line(title: String, tally: DayTally) -> String {
        if tally.isEmpty {
            return "\(title) · no breaks yet"
        }
        return "\(title) · \(tally.completed) done, \(tally.skipped) skipped, \(tally.snoozed) snoozed"
    }

    /**
     * @brief Storage key for a date.
     * @param date Instant to place on a calendar day.
     * @return A `yyyy-MM-dd` key.
     */
    private func dayKey(_ date: Date) -> String {
        dayFormatter.string(from: calendar.startOfDay(for: date))
    }

    /**
     * @brief Reads the stored day map.
     * @return Decoded counts, or an empty map.
     */
    private func load() -> [String: DayTally] {
        guard let data = defaults.data(forKey: Self.storageKey) else {
            return [:]
        }
        return (try? JSONDecoder().decode([String: DayTally].self, from: data)) ?? [:]
    }

    /**
     * @brief Writes the day map.
     * @param days Counts keyed by `yyyy-MM-dd`.
     */
    private func store(_ days: [String: DayTally]) {
        guard let data = try? JSONEncoder().encode(days) else {
            return
        }
        defaults.set(data, forKey: Self.storageKey)
    }

    /**
     * @brief Drops days older than the history window.
     * @param days Stored counts.
     * @param keeping How many recent days to retain.
     * @return The pruned map.
     */
    private func prune(_ days: [String: DayTally], keeping: Int) -> [String: DayTally] {
        let cutoff = calendar.date(byAdding: .day, value: -(keeping - 1), to: calendar.startOfDay(for: now())) ?? now()
        return days.filter { entry in
            guard let day = dayFormatter.date(from: entry.key) else {
                return false
            }
            return day >= cutoff
        }
    }
}
