import AppKit
import Foundation

/**
 * @brief Schedules eye breaks and keeps that schedule across relaunch and sleep.
 *
 * The next break is an absolute date, so an hour of real work is an hour even if
 * the run loop is briefly busy. A live meeting holds a due break and is rechecked
 * every couple of seconds. Sleep, lock, unlock, and launch after the Mac was away
 * start a fresh interval instead of showing a rest the moment the user returns.
 * Several missed intervals still become one rest.
 */
@MainActor
final class BreakCoordinator {
    /// @brief Seconds between the end of one break and the start of the next.
    private(set) var intervalSeconds: TimeInterval

    /// @brief When the next full-screen break should appear.
    private(set) var nextBreakAt: Date

    /// @brief True while reminders are suspended from the menu.
    private(set) var isPaused: Bool

    /// @brief True while the optional 20-20-20 schedule is on.
    private(set) var usesTwentyTwentyTwenty: Bool

    /// @brief Preferred rest length when 20-20-20 is off, in seconds.
    private(set) var preferredBreakDuration: TimeInterval

    /// @brief True while a due break is waiting because a meeting is live.
    private(set) var isWaitingForMeeting: Bool = false

    /// @brief True while the full-screen rest is on screen.
    private(set) var isPresenting: Bool = false

    /// @brief Called after the schedule or pause state changes so the menu bar can refresh.
    var onScheduleChanged: (() -> Void)?

    /// @brief Called when a rest has closed and the menu can show an alert.
    var onIdle: (() -> Void)?

    /// @brief Fires when the next break is due.
    private var timer: Timer?

    /// @brief Strict timer that rechecks a deferred meeting every couple of seconds.
    private var meetingWatch: DispatchSourceTimer?

    /// @brief True while a meeting check is already running off the main thread.
    private var meetingCheckInFlight: Bool = false

    /// @brief Last meeting phrase written to the log, so a steady call is not logged every tick.
    private var lastMeetingPhrase: String?

    /// @brief Keeps the meeting recheck from being coalesced while a due break is waiting.
    private var meetingActivity: NSObjectProtocol?

    /// @brief One-shot work used to show an overdue break just after launch.
    private var deferredWork: DispatchWorkItem?

    /// @brief Full-screen windows for the break that is currently up.
    private var overlay: BreakOverlayController?

    /// @brief Interval to restore when 20-20-20 is turned off.
    private var savedInterval: TimeInterval

    /// @brief True when a due break is waiting for unlock or for the display to wake.
    private var waitingForUnlock = false

    /// @brief True after the display has gone to sleep and before it wakes.
    private var displayAsleep = false

    /// @brief Observers for wake, sleep, lock, and unlock.
    private var observers: [NSObjectProtocol] = []

    /// @brief Where the schedule is stored.
    private let defaults = UserDefaults.standard

    /// @brief Daily and weekly counts for the menu.
    private let stats = BreakStats()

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
        /// @brief Whether 20-20-20 mode is on.
        static let twenty = "usesTwentyTwentyTwenty"
        /// @brief Interval saved before 20-20-20 was turned on.
        static let savedInterval = "intervalBeforeTwentyTwentyTwenty"
        /// @brief Preferred rest length when 20-20-20 is off, in seconds.
        static let breakDuration = "breakDurationSeconds"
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
        usesTwentyTwentyTwenty = defaults.bool(forKey: Keys.twenty)
        let storedSaved = defaults.double(forKey: Keys.savedInterval)
        if storedSaved >= BreakTiming.minimumInterval {
            savedInterval = min(storedSaved, BreakTiming.maximumInterval)
        } else {
            savedInterval = intervalSeconds
        }
        let storedDuration = defaults.double(forKey: Keys.breakDuration)
        if storedDuration >= BreakTiming.minimumBreakDuration {
            preferredBreakDuration = min(storedDuration, BreakTiming.maximumBreakDuration)
        } else {
            preferredBreakDuration = BreakTiming.breakDuration
        }
        if usesTwentyTwentyTwenty {
            intervalSeconds = BreakTiming.twentyTwentyTwentyInterval
        }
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
        if isWaitingForMeeting {
            return "Waiting until the meeting ends"
        }
        let seconds = max(0, Int(nextBreakAt.timeIntervalSinceNow.rounded(.up)))
        if seconds <= 1 {
            return "Next break is due"
        }
        return "Next break in \(Self.format(seconds: seconds))"
    }

    /**
     * @brief How long the rest on screen should last.
     *
     * 20-20-20 always uses twenty seconds. Otherwise the menu choice is used,
     * defaulting to one minute.
     */
    var breakDuration: TimeInterval {
        usesTwentyTwentyTwenty ? BreakTiming.twentyTwentyTwentyDuration : preferredBreakDuration
    }

    /**
     * @brief Scene that matches the current mode.
     */
    var restStyle: RestStyle {
        usesTwentyTwentyTwenty ? .twentyTwentyTwenty : .standard
    }

    /**
     * @brief Today's counts, drawn on the rest screen.
     */
    var todayTally: DayTally {
        stats.today()
    }

    /**
     * @brief This week's counts, drawn on the rest screen.
     */
    var weekTally: DayTally {
        stats.thisWeek()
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
                self?.presentBreak(ignoringMeeting: true)
            }
            deferredWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            return
        }
        guard !isPaused else {
            return
        }
        armFromSavedDate()
        eyeLog("meeting check: \(Self.describe(MeetingState.signal())).")
    }

    /**
     * @brief Shows the full-screen rest immediately.
     */
    func takeBreakNow() {
        presentBreak(ignoringMeeting: true)
    }

    /**
     * @brief Postpones the next rest by a few minutes.
     *
     * A rest that is already up closes. A rest that was waiting for a meeting
     * stays down until this delay ends, even if the meeting ends first.
     * @param seconds How long to wait. Five and ten minutes are the menu choices.
     */
    func snooze(for seconds: TimeInterval) {
        guard seconds > 0 else {
            return
        }
        if isPresenting {
            overlay?.dismiss(reason: .snoozed(seconds))
            return
        }
        let start = (nextBreakAt > Date() && !isWaitingForMeeting) ? nextBreakAt : Date()
        applySnooze(until: start.addingTimeInterval(seconds))
    }

    /**
     * @brief Turns the 20-20-20 schedule on or off.
     *
     * On uses a 20 minute gap and a 20 second rest. Off restores the previous gap
     * and the preferred rest length from the menu.
     * @param enabled Pass true to use 20-20-20.
     */
    func setTwentyTwentyTwenty(_ enabled: Bool) {
        guard enabled != usesTwentyTwentyTwenty else {
            return
        }
        if enabled {
            savedInterval = intervalSeconds
            usesTwentyTwentyTwenty = true
            intervalSeconds = BreakTiming.twentyTwentyTwentyInterval
        } else {
            usesTwentyTwentyTwenty = false
            intervalSeconds = savedInterval
        }
        persist()
        guard !isPaused, !isPresenting else {
            onScheduleChanged?()
            return
        }
        setWaitingForMeeting(false)
        waitingForUnlock = false
        nextBreakAt = Date().addingTimeInterval(intervalSeconds)
        persist()
        scheduleTimer()
        onScheduleChanged?()
    }

    /**
     * @brief Sets how long the rest stays on screen.
     *
     * Choosing a duration turns 20-20-20 off, because that mode owns the rest length.
     * The next break time is left alone; only the on-screen countdown changes.
     * @param seconds Rest length. Values outside the allowed range are ignored.
     */
    func setBreakDuration(_ seconds: TimeInterval) {
        guard seconds >= BreakTiming.minimumBreakDuration, seconds <= BreakTiming.maximumBreakDuration else {
            return
        }
        if usesTwentyTwentyTwenty {
            usesTwentyTwentyTwenty = false
            intervalSeconds = savedInterval
            if !isPaused && !isPresenting {
                nextBreakAt = Date().addingTimeInterval(intervalSeconds)
                scheduleTimer()
            }
        }
        preferredBreakDuration = seconds
        persist()
        onScheduleChanged?()
        eyeLog("break duration set to \(Self.format(seconds: Int(seconds))).")
    }

    /**
     * @brief Sets how often breaks appear and restarts the wait from now.
     *
     * Choosing an interval turns 20-20-20 off, because that mode owns the gap.
     * @param seconds Gap between breaks. Values outside the allowed range are ignored.
     */
    func setInterval(_ seconds: TimeInterval) {
        guard seconds >= BreakTiming.minimumInterval, seconds <= BreakTiming.maximumInterval else {
            return
        }
        if usesTwentyTwentyTwenty {
            usesTwentyTwentyTwenty = false
        }
        savedInterval = seconds
        intervalSeconds = seconds
        persist()
        guard !isPaused, !isPresenting else {
            onScheduleChanged?()
            return
        }
        waitingForUnlock = false
        setWaitingForMeeting(false)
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
        setWaitingForMeeting(false)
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
        defaults.set(usesTwentyTwentyTwenty, forKey: Keys.twenty)
        defaults.set(savedInterval, forKey: Keys.savedInterval)
        defaults.set(preferredBreakDuration, forKey: Keys.breakDuration)
    }

    /**
     * @brief Records a snooze and arms the postponed rest.
     * @param date When the next rest should appear.
     */
    private func applySnooze(until date: Date) {
        stats.record(.snoozed(date.timeIntervalSinceNow))
        waitingForUnlock = false
        setWaitingForMeeting(false)
        deferredWork?.cancel()
        nextBreakAt = date
        persist()
        if !isPaused && !isPresenting {
            scheduleTimer()
        }
        eyeLog("snoozed. Next break in \(Self.format(seconds: max(0, Int(date.timeIntervalSinceNow.rounded(.up))))).")
        onScheduleChanged?()
    }

    /**
     * @brief Arms a future break from the saved date.
     *
     * A break that came due while Eye Break was not running starts a fresh gap.
     * The user was already away from the Mac, so the rest does not appear at launch.
     */
    private func armFromSavedDate() {
        let now = Date()
        if nextBreakAt > now {
            scheduleTimer()
            return
        }
        restartScheduleAfterAway(reason: "missed while away")
    }

    /**
     * @brief Clears a deferred rest and starts a full interval from now.
     *
     * Used after sleep, lock, unlock, or launch when the user was already away.
     * @param reason Short phrase written to the log.
     */
    private func restartScheduleAfterAway(reason: String) {
        waitingForUnlock = false
        setWaitingForMeeting(false)
        deferredWork?.cancel()
        nextBreakAt = Date().addingTimeInterval(intervalSeconds)
        persist()
        scheduleTimer()
        eyeLog("\(reason). Next break in \(Self.format(seconds: Int(intervalSeconds))).")
        onScheduleChanged?()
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
        if isWaitingForMeeting {
            fireDate = Date().addingTimeInterval(BreakTiming.meetingRetry)
        } else if waitingForUnlock || displayAsleep || ScreenState.isLocked() {
            fireDate = Date().addingTimeInterval(BreakTiming.deferRetry)
        } else {
            fireDate = nextBreakAt
        }
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.timerFired()
            }
        }
        timer.tolerance = isWaitingForMeeting ? 0.2 : 1
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /**
     * @brief Records that a due break is, or is no longer, waiting on a meeting.
     *
     * Waiting arms a strict two-second recheck and a short activity assertion so
     * macOS does not postpone that recheck for minutes. Clearing the wait releases both.
     * @param waiting Pass true while the rest should stay down for a live meeting.
     */
    private func setWaitingForMeeting(_ waiting: Bool) {
        isWaitingForMeeting = waiting
        if waiting {
            startMeetingWatch()
            holdMeetingActivity()
            return
        }
        stopMeetingWatch()
        releaseMeetingActivity()
        meetingCheckInFlight = false
        lastMeetingPhrase = nil
    }

    /**
     * @brief Starts the repeating meeting recheck if it is not already running.
     */
    private func startMeetingWatch() {
        guard meetingWatch == nil else {
            return
        }
        let source = DispatchSource.makeTimerSource(flags: [.strict], queue: .main)
        let interval = BreakTiming.meetingRetry
        source.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(200))
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.recheckDeferredMeeting()
            }
        }
        source.resume()
        meetingWatch = source
    }

    /**
     * @brief Stops the repeating meeting recheck.
     */
    private func stopMeetingWatch() {
        meetingWatch?.setEventHandler {}
        meetingWatch?.cancel()
        meetingWatch = nil
    }

    /**
     * @brief Asks the system not to coalesce timers until the meeting wait ends.
     */
    private func holdMeetingActivity() {
        guard meetingActivity == nil else {
            return
        }
        meetingActivity = ProcessInfo.processInfo.beginActivity(
            options: [.latencyCritical],
            reason: "Waiting for a meeting to end"
        )
    }

    /**
     * @brief Releases the assertion that kept the meeting recheck on time.
     */
    private func releaseMeetingActivity() {
        guard let meetingActivity else {
            return
        }
        ProcessInfo.processInfo.endActivity(meetingActivity)
        self.meetingActivity = nil
    }

    /**
     * @brief Checks again whether a deferred meeting is still live.
     *
     * The device query runs off the main thread. A slow camera check cannot freeze
     * the menu or skip the next tick, and a tick that finds the call over shows the rest.
     */
    private func recheckDeferredMeeting() {
        guard isWaitingForMeeting, !isPaused, !isPresenting else {
            return
        }
        guard !meetingCheckInFlight else {
            return
        }
        meetingCheckInFlight = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let signal = MeetingState.signal()
            Task { @MainActor in
                guard let self else {
                    return
                }
                self.meetingCheckInFlight = false
                guard self.isWaitingForMeeting, !self.isPaused, !self.isPresenting else {
                    return
                }
                if signal.isLive {
                    let phrase = Self.describe(signal)
                    if phrase != self.lastMeetingPhrase {
                        self.lastMeetingPhrase = phrase
                        eyeLog("still in a meeting, \(phrase).")
                    }
                    return
                }
                self.lastMeetingPhrase = nil
                eyeLog("meeting ended.")
                self.presentBreak(confirmedClear: true)
            }
        }
    }

    /**
     * @brief Reacts to the schedule timer.
     */
    private func timerFired() {
        guard !isPaused, !isPresenting else {
            return
        }
        if isWaitingForMeeting {
            recheckDeferredMeeting()
            scheduleTimer()
            return
        }
        if waitingForUnlock || displayAsleep || ScreenState.isLocked() || Date() >= nextBreakAt {
            presentBreak()
        } else {
            scheduleTimer()
        }
    }

    /**
     * @brief Covers every display, unless the Mac is locked, asleep, or in a meeting.
     * @param ignoringMeeting When true, a live meeting does not hold the rest back.
     *        Used for Take a Break Now.
     * @param confirmedClear When true, a recheck already found the meeting over, so the
     *        rest is shown without querying the camera again on the main thread.
     */
    private func presentBreak(ignoringMeeting: Bool = false, confirmedClear: Bool = false) {
        guard !isPresenting else {
            return
        }
        if displayAsleep || ScreenState.isLocked() {
            waitingForUnlock = true
            setWaitingForMeeting(false)
            scheduleTimer()
            onScheduleChanged?()
            return
        }
        if !ignoringMeeting && !confirmedClear, let signal = liveMeetingSignal() {
            setWaitingForMeeting(true)
            scheduleTimer()
            onScheduleChanged?()
            let phrase = Self.describe(signal)
            if phrase != lastMeetingPhrase {
                lastMeetingPhrase = phrase
                eyeLog("break deferred, \(phrase).")
            }
            return
        }
        waitingForUnlock = false
        setWaitingForMeeting(false)
        deferredWork?.cancel()
        timer?.invalidate()
        timer = nil
        isPresenting = true

        let duration = breakDuration
        let overlay = BreakOverlayController()
        overlay.onFinish = { [weak self] reason in
            self?.handleBreakFinished(reason)
        }
        self.overlay = overlay
        overlay.present(
            duration: duration,
            style: restStyle,
            today: todayTally,
            week: weekTally
        )
        onScheduleChanged?()
        eyeLog("on screen for \(Int(duration))s across \(NSScreen.screens.count) display(s).")
    }

    /**
     * @brief Meeting signal when a rest should stay down, otherwise nil.
     */
    private func liveMeetingSignal() -> MeetingSignal? {
        let signal = MeetingState.signal()
        return signal.isLive ? signal : nil
    }

    /**
     * @brief Short log phrase for a meeting signal.
     * @param signal Why the rest is waiting.
     * @return A phrase that does not include window titles or user content.
     */
    private static func describe(_ signal: MeetingSignal) -> String {
        switch signal {
        case .none:
            return "no meeting"
        case .frontmostApp(let bundleID):
            return "frontmost \(bundleID)"
        case .camera:
            return "camera in use"
        case .screenCapture:
            return "screen being shared"
        case .microphone:
            return "microphone in use during a call"
        }
    }

    /**
     * @brief Records that the rest ended and arms the following break.
     * @param reason Why the full-screen windows closed.
     */
    private func handleBreakFinished(_ reason: BreakEndReason) {
        overlay = nil
        isPresenting = false
        defer { onIdle?() }
        switch reason {
        case .interrupted:
            restartScheduleAfterAway(reason: "interrupted by lock or sleep")
            return
        case .snoozed(let seconds):
            applySnooze(until: Date().addingTimeInterval(seconds))
            return
        case .skipped, .completed:
            stats.record(reason)
            waitingForUnlock = false
            setWaitingForMeeting(false)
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
     * @brief Listens for sleep, wake, lock, and unlock so an away period restarts the gap.
     */
    private func installObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        observers.append(workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleFrontAppChanged()
            }
        })

        observers.append(workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.recheckDeferredMeeting()
            }
        })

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
     * @brief Starts a fresh interval after the Mac wakes or the user unlocks.
     *
     * A break that came due while the laptop was asleep or locked is dropped.
     * The user was already away from the screen, so the rest waits a full gap.
     */
    private func handleWake() {
        guard !isPaused, !isPresenting else {
            return
        }
        restartScheduleAfterAway(reason: "back from sleep or lock")
    }

    /**
     * @brief Rechecks a deferred meeting as soon as another app comes forward.
     */
    private func handleFrontAppChanged() {
        recheckDeferredMeeting()
    }

    /**
     * @brief Drops the overlay if the screen locks so the password field stays reachable.
     */
    private func handleLock() {
        waitingForUnlock = false
        guard isPresenting else {
            return
        }
        overlay?.dismiss(reason: .interrupted)
    }
}
