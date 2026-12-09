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
    /// @brief Default length of the on-screen rest when 20-20-20 is off, in seconds.
    static let breakDuration: TimeInterval = 60

    /// @brief Shortest rest the menu will accept, in seconds.
    static let minimumBreakDuration: TimeInterval = 5

    /// @brief Longest rest the menu will accept, in seconds.
    static let maximumBreakDuration: TimeInterval = 5 * 60

    /// @brief Gap used by the optional 20-20-20 mode, in seconds.
    static let twentyTwentyTwentyInterval: TimeInterval = 20 * 60

    /// @brief How long a 20-20-20 rest stays up, in seconds.
    static let twentyTwentyTwentyDuration: TimeInterval = 20

    /// @brief Short snooze, in seconds.
    static let snoozeShort: TimeInterval = 5 * 60

    /// @brief Longer snooze, in seconds.
    static let snoozeLong: TimeInterval = 10 * 60

    /// @brief How long the closing line stays up after the stopwatch finishes.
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

    /// @brief How often to recheck a break that is waiting for a meeting to end.
    ///
    /// Two seconds is short on purpose. A longer timer gets coalesced while Eye Break
    /// has no windows, so a meeting that already ended can keep the rest waiting for minutes.
    static let meetingRetry: TimeInterval = 2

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

    /**
     * @brief Menu presets for how long the rest stays on screen.
     *
     * 20-20-20 still forces a 20 second rest. These choices apply when that mode is off.
     */
    static let breakDurationPresets: [(title: String, seconds: TimeInterval)] = [
        ("5 seconds", 5),
        ("15 seconds", 15),
        ("30 seconds", 30),
        ("1 minute", 60),
        ("2 minutes", 2 * 60),
        ("5 minutes", 5 * 60)
    ]
}

/**
 * @brief Name signed on the app and on every rest screen.
 */
enum AppSignature {
    /// @brief Stage name drawn at the bottom right of each rest screen.
    static let credit = "By CortexRipper"

    /// @brief Repository opened by the Contribute link on the rest screen.
    static let repository = URL(string: "https://github.com/sourabhedake/EyeBreak")!
}

/**
 * @brief Which rest scene to show.
 */
enum RestStyle {
    /// @brief The usual one-minute pause.
    case standard
    /// @brief Twenty seconds of looking away.
    case twentyTwentyTwenty
}

/**
 * @brief Why a full-screen break went away.
 */
enum BreakEndReason: Equatable {
    /// @brief The user pressed Skip or Escape.
    case skipped
    /// @brief The stopwatch finished.
    case completed
    /// @brief The screen locked while the break was up, so it must not cover the password field.
    case interrupted
    /// @brief The user asked to be reminded after this many seconds.
    case snoozed(TimeInterval)
}
