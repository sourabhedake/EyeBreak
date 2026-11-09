import AppKit
import Foundation

/**
 * @brief Schedules eye breaks and keeps that schedule across relaunch and sleep.
 *
 * The next break is an absolute date, so an hour of real work is an hour even if
 * the run loop is briefly busy. If the display is asleep or the screen is locked
 * when that date arrives, the break waits and appears once the Mac is usable again.
 */
@MainActor
final class BreakCoordinator {
    /// @brief Seconds between the end of one break and the start of the next.
    private(set) var intervalSeconds: TimeInterval

    /// @brief When the next full-screen break should appear.
    private(set) var nextBreakAt: Date

    /// @brief True while reminders are suspended from the menu.
    private(set) var isPaused: Bool

    /// @brief True while the full-screen rest is on screen.
    private(set) var isPresenting: Bool = false

    /// @brief Called after the schedule or pause state changes so the menu bar can refresh.
    var onScheduleChanged: (() -> Void)?

    /// @brief Fires when the next break is due.
    private var timer: Timer?

    /// @brief One-shot work used to show an overdue break just after launch.
    private var deferredWork: DispatchWorkItem?

    /// @brief Full-screen windows for the break that is currently up.
    private var overlay: BreakOverlayController?

    /// @brief True when a due break is waiting for unlock or for the display to wake.
    private var waitingForUnlock = false

    /// @brief True after the display has gone to sleep and before it wakes.
    private var displayAsleep = false

    /// @brief Observers for wake, sleep, lock, and unlock.
    private var observers: [NSObjectProtocol] = []

    /// @brief Where the schedule is stored.
    private let defaults = UserDefaults.standard

    /**
     * @brief Stored keys for the schedule.
     */
    private enum Keys {
        /// @brief Interval between breaks, in seconds.
        static let interval = "intervalSeconds"
        /// @brief Absolute date of the next break, as timeIntervalSince1970.
        static let nextBreakAt = "nextBreakAt"
        /// @brief Whether reminders are paused.
        static let paused = "remindersPaused"
    }

    /**
     * @brief Loads the saved schedule, or starts a one-hour wait on first launch.
     */
    init() {
        let storedInterval = defaults.double(forKey: Keys.interval)
        if storedInterval >= BreakTiming.minimumInterval {
            intervalSeconds = min(storedInterval, BreakTiming.maximumInterval)
        } else {
            intervalSeconds = BreakTiming.defaultInterval
        }
        isPaused = defaults.bool(forKey: Keys.paused)
        if defaults.object(forKey: Keys.nextBreakAt) != nil {
            nextBreakAt = Date(timeIntervalSince1970: defaults.double(forKey: Keys.nextBreakAt))
        } else {
            nextBreakAt = Date().addingTimeInterval(intervalSeconds)
            persist()
        }
    }

    /**
     * @brief Phrase for the menu, such as "Next break in 42m".
     */
    var nextBreakDescription: String {
        if isPresenting {
            return "Break in progress"
        }
        if isPaused {
            return "Reminders are paused"
        }
        let seconds = max(0, Int(nextBreakAt.timeIntervalSinceNow.rounded(.up)))
        if seconds <= 1 {
            return "Next break is due"
        }
        return "Next break in \(Self.format(seconds: seconds))"
    }

    /**
     * @brief Starts observers and arms the timer.
     * @param presentImmediately When true, the break covers the screen right away.
     *        Used so a preview can be launched from the command line.
     */
    func start(presentImmediately: Bool) {
        installObservers()
        if presentImmediately {
            let work = DispatchWorkItem { [weak self] in
                self?.presentBreak()
            }
            deferredWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            return
        }
        guard !isPaused else {
            return
        }
        armFromSavedDate()
    }

    /**
     * @brief Shows the full-screen rest immediately.
     */
    func takeBreakNow() {
        presentBreak()
    }

    /**
     * @brief Sets how often breaks appear and restarts the wait from now.
     * @param seconds Gap between breaks. Values outside the allowed range are ignored.
     */
    func setInterval(_ seconds: TimeInterval) {
        guard seconds >= BreakTiming.minimumInterval, seconds <= BreakTiming.maximumInterval else {
            return
        }
        intervalSeconds = seconds
        persist()
        guard !isPaused, !isPresenting else {
            onScheduleChanged?()
            return
        }
        waitingForUnlock = false
        nextBreakAt = Date().addingTimeInterval(seconds)
        persist()
        scheduleTimer()
        onScheduleChanged?()
    }

    /**
     * @brief Suspends or resumes automatic breaks.
     * @param paused Pass true to stop popups until they are resumed.
     */
    func setPaused(_ paused: Bool) {
        isPaused = paused
        waitingForUnlock = false
        deferredWork?.cancel()
        if paused {
            timer?.invalidate()
            timer = nil
        } else if !isPresenting {
            nextBreakAt = Date().addingTimeInterval(intervalSeconds)
            scheduleTimer()
        }
        persist()
        onScheduleChanged?()
    }

    /**
     * @brief Formats a duration for the menu.
     * @param seconds Whole seconds to format.
     * @return A compact string such as "1h 5m" or "12m 4s".
     */
    private static func format(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if minutes > 0 {
            return secs > 0 ? "\(minutes)m \(secs)s" : "\(minutes)m"
        }
        return "\(secs)s"
    }

    /**
     * @brief Writes the schedule to UserDefaults.
     */
    private func persist() {
        defaults.set(intervalSeconds, forKey: Keys.interval)
        defaults.set(nextBreakAt.timeIntervalSince1970, forKey: Keys.nextBreakAt)
        defaults.set(isPaused, forKey: Keys.paused)
    }

    /**
     * @brief Arms a future break, or shows one that came due while the app was not running.
     */
    private func armFromSavedDate() {
        let now = Date()
        if nextBreakAt > now {
            scheduleTimer()
            return
        }
        let lateness = now.timeIntervalSince(nextBreakAt)
        if lateness <= intervalSeconds {
            schedulePresentation(after: BreakTiming.overdueDelay)
        } else {
            nextBreakAt = now.addingTimeInterval(intervalSeconds)
            persist()
            scheduleTimer()
        }
    }

    /**
     * @brief Shows the break after a short delay.
     * @param delay Seconds to wait before presenting.
     */
    private func schedulePresentation(after delay: TimeInterval) {
        deferredWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.presentBreak()
        }
        deferredWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /**
     * @brief Arms a timer for the next break, or a short retry when the break is deferred.
     */
    private func scheduleTimer() {
        timer?.invalidate()
        let fireDate: Date
        if waitingForUnlock || displayAsleep || ScreenState.isLocked() {
            fireDate = Date().addingTimeInterval(BreakTiming.deferRetry)
        } else {
            fireDate = nextBreakAt
        }
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.timerFired()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /**
     * @brief Reacts to the schedule timer.
     */
    private func timerFired() {
        guard !isPaused, !isPresenting else {
            return
        }
        if waitingForUnlock || displayAsleep || ScreenState.isLocked() || Date() >= nextBreakAt {
            presentBreak()
        } else {
            scheduleTimer()
        }
    }

    /**
     * @brief Covers every display, unless the Mac is locked or the display is asleep.
     */
    private func presentBreak() {
        guard !isPresenting else {
            return
        }
        if displayAsleep || ScreenState.isLocked() {
            waitingForUnlock = true
            scheduleTimer()
            onScheduleChanged?()
            return
        }
        waitingForUnlock = false
        deferredWork?.cancel()
        timer?.invalidate()
        timer = nil
        isPresenting = true

        let overlay = BreakOverlayController()
        overlay.onFinish = { [weak self] reason in
            self?.handleBreakFinished(reason)
        }
        self.overlay = overlay
        overlay.present(duration: BreakTiming.breakDuration)
        onScheduleChanged?()
        eyeLog("on screen for one minute across \(NSScreen.screens.count) display(s).")
    }

    /**
     * @brief Records that the rest ended and arms the following break.
     * @param reason Why the full-screen windows closed.
     */
    private func handleBreakFinished(_ reason: BreakEndReason) {
        overlay = nil
        isPresenting = false
        switch reason {
        case .interrupted:
            waitingForUnlock = true
            scheduleTimer()
        case .skipped, .completed:
            waitingForUnlock = false
            guard !isPaused else {
                onScheduleChanged?()
                return
            }
            nextBreakAt = Date().addingTimeInterval(intervalSeconds)
            persist()
            scheduleTimer()
            let outcome = reason == .completed ? "finished" : "skipped"
            eyeLog("\(outcome). Next break in \(Self.format(seconds: Int(intervalSeconds))).")
        }
        onScheduleChanged?()
    }

    /**
     * @brief Listens for sleep, wake, lock, and unlock so a due break still appears.
     */
    private func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        observers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleWake()
            }
        })

        observers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.displayAsleep = true
            }
        })

        observers.append(workspace.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.displayAsleep = false
                self?.handleWake()
            }
        })

        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleLock()
            }
        })

        observers.append(distributed.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleWake()
            }
        })
    }

    /**
     * @brief Shows a break that came due while the Mac was asleep or locked.
     */
    private func handleWake() {
        guard !isPaused, !isPresenting else {
            return
        }
        if waitingForUnlock || Date() >= nextBreakAt {
            waitingForUnlock = false
            schedulePresentation(after: BreakTiming.overdueDelay)
        } else {
            scheduleTimer()
        }
    }

    /**
     * @brief Drops the overlay if the screen locks so the password field stays reachable.
     */
    private func handleLock() {
        guard isPresenting else {
            waitingForUnlock = Date() >= nextBreakAt
            return
        }
        overlay?.dismiss(reason: .interrupted)
    }
}
