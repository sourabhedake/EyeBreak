import Darwin
import Foundation

/**
 * @brief Writes a diagnostic line immediately, even when stderr is redirected.
 * @param message Text to record.
 */
func eyeLog(_ message: String) {
    fputs("Eye Break: \(message)\n", stderr)
    fflush(stderr)
}

/**
 * @brief Tunable timings shared by the scheduler and the full-screen rest.
 */
enum BreakTiming {
    /// @brief How long the on-screen rest lasts, in seconds.
    static let breakDuration: TimeInterval = 60

    /// @brief How long the closing line stays up after the stopwatch reaches one minute.
    static let completionHold: TimeInterval = 1.2

    /// @brief Default gap between breaks. One hour.
    static let defaultInterval: TimeInterval = 60 * 60

    /// @brief Shortest interval the menu will accept, in seconds.
    static let minimumInterval: TimeInterval = 60

    /// @brief Longest custom interval, in seconds. Four hours.
    static let maximumInterval: TimeInterval = 240 * 60

    /// @brief Delay before an overdue break appears, so launch can finish first.
    static let overdueDelay: TimeInterval = 2

    /// @brief How often to recheck a break that was deferred because the screen was locked or asleep.
    static let deferRetry: TimeInterval = 30

    /**
     * @brief Menu presets for the gap between breaks.
     *
     * Each pair is a title and a duration in seconds.
     */
    static let intervalPresets: [(title: String, seconds: TimeInterval)] = [
        ("15 minutes", 15 * 60),
        ("30 minutes", 30 * 60),
        ("45 minutes", 45 * 60),
        ("1 hour", 60 * 60),
        ("90 minutes", 90 * 60),
        ("2 hours", 2 * 60 * 60)
    ]
}

/**
 * @brief Name signed on the app and on every rest screen.
 */
enum AppSignature {
    /// @brief Stage name drawn at the bottom right of each rest screen.
    static let credit = "By CortexRipper"

    /// @brief Repository opened by the Contribute link on the rest screen.
    static let repository = URL(string: "https://git.pubmatic.com/sourabh-edake/EyeBreak")!
}

/**
 * @brief Why a full-screen break went away.
 */
enum BreakEndReason {
    /// @brief The user pressed Skip or Escape.
    case skipped
    /// @brief The one-minute stopwatch finished.
    case completed
    /// @brief The screen locked while the break was up, so it must not cover the password field.
    case interrupted
}
