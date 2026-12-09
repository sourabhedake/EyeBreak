import AppKit
import SwiftUI

/**
 * @brief Borderless window that can become key so Skip and Escape work.
 */
final class KeyableWindow: NSWindow {
    /// @brief Allows the borderless window to take keyboard focus for Escape.
    override var canBecomeKey: Bool { true }

    /// @brief Allows the window to become main while the break is up.
    override var canBecomeMain: Bool { true }
}

/**
 * @brief Puts the rest scene on every connected display and tears it down together.
 */
@MainActor
final class BreakOverlayController {
    /// @brief Called once when every window has closed.
    var onFinish: ((BreakEndReason) -> Void)?

    /// @brief One window per display, keyed by the display's Quartz ID.
    private var covers: [CGDirectDisplayID: NSWindow] = [:]

    /// @brief Local keyboard monitor that turns Escape into Skip.
    private var keyMonitor: Any?

    /// @brief Timer that plays the "look back" chime when the minute ends.
    private var chimeTask: Task<Void, Never>?

    /// @brief Timer that closes the rest after the minute and the short hold.
    private var completionTask: Task<Void, Never>?

    /// @brief Watches for displays being connected or rearranged during the rest.
    private var screenObserver: NSObjectProtocol?

    /// @brief True after skip, completion, or interrupt has already started teardown.
    private var didFinish = false

    /// @brief Shared stopwatch start, so a display connected mid-rest shows the same time.
    private var breakStartedAt = Date()

    /// @brief Stopwatch length for the rest that is on screen, in seconds.
    private var breakDuration: TimeInterval = BreakTiming.breakDuration

    /// @brief Copy and stopwatch style for the rest that is on screen.
    private var restStyle: RestStyle = .standard

    /// @brief Today's counts, drawn on every display.
    private var todayTally = DayTally()

    /// @brief This week's counts, drawn on every display.
    private var weekTally = DayTally()

    /// @brief The app that was in front before the break, so focus can return.
    private var previousApp: NSRunningApplication?

    /**
     * @brief Covers every display with the rest scene.
     * @param duration Stopwatch length, in seconds.
     * @param style Which rest copy to show.
     * @param today Today's counts.
     * @param week This week's counts.
     */
    func present(duration: TimeInterval, style: RestStyle, today: DayTally, week: DayTally) {
        closePanels()
        didFinish = false
        previousApp = NSWorkspace.shared.frontmostApplication
        breakStartedAt = Date()
        breakDuration = duration
        restStyle = style
        todayTally = today
        weekTally = week
        guard !NSScreen.screens.isEmpty else {
            finish(.skipped)
            return
        }

        installEscapeMonitor()
        scheduleChime(startedAt: breakStartedAt, duration: duration)
        scheduleCompletion(startedAt: breakStartedAt, duration: duration)
        observeScreens()
        NSSound(named: "Tink")?.play()

        coverConnectedScreens(animated: true)
        claimKeyboardFocus()
        scheduleRefit()
    }

    /**
     * @brief Puts or moves a rest window onto every display macOS currently reports.
     * @param animated When true, windows that were just created fade in.
     */
    private func coverConnectedScreens(animated: Bool) {
        let screens = NSScreen.screens
        var seen = Set<CGDirectDisplayID>()
        for screen in screens {
            guard let id = displayID(of: screen) else {
                continue
            }
            seen.insert(id)
            if let existing = covers[id] {
                place(existing, on: screen)
                continue
            }
            let window = makePanel(
                on: screen,
                startedAt: breakStartedAt,
                duration: breakDuration,
                style: restStyle,
                today: todayTally,
                week: weekTally,
                reportsCompletion: false
            )
            covers[id] = window
            window.alphaValue = animated ? 0.01 : 1
            place(window, on: screen)
            guard animated else {
                continue
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.45
                window.animator().alphaValue = 1
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.claimKeyboardFocus()
                }
            })
        }

        let removed = covers.keys.filter { !seen.contains($0) }
        for id in removed {
            covers[id]?.orderOut(nil)
            covers[id]?.close()
            covers.removeValue(forKey: id)
        }

        claimKeyboardFocus()
        let frames = screens.map { "\($0.frame)" }.joined(separator: ", ")
        eyeLog("covering \(seen.count) display(s): \(frames)")
    }

    /**
     * @brief Makes Eye Break the active app and the rest window the key window.
     *
     * Without this, Escape and the Skip control wait until the user clicks the cover,
     * because a menu-bar agent does not keep keyboard focus by default.
     */
    private func claimKeyboardFocus() {
        guard !didFinish, !covers.isEmpty else {
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let screens = NSScreen.screens
        let target = activeScreen(among: screens).flatMap { displayID(of: $0) }.flatMap { covers[$0] }
            ?? covers.values.first
        guard let target else {
            return
        }
        target.makeKeyAndOrderFront(nil)
        if let content = target.contentView {
            target.makeFirstResponder(content)
        }
    }

    /**
     * @brief Moves a window to a display after the window server has assigned it a screen.
     *
     * AppKit can pull a new window onto the main display unless its frame is set again
     * once the window is on screen.
     */
    private func scheduleRefit() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !self.didFinish else {
                return
            }
            self.refitWindows()
            self.claimKeyboardFocus()
        }
    }

    /**
     * @brief Locks every rest window to the full frame of its display.
     */
    private func refitWindows() {
        for screen in NSScreen.screens {
            guard let id = displayID(of: screen), let window = covers[id] else {
                continue
            }
            place(window, on: screen)
        }
    }

    /**
     * @brief Shows a window over one display, including its menu bar and Dock.
     * @param window Window that belongs to the display.
     * @param screen Display to cover.
     */
    private func place(_ window: NSWindow, on screen: NSScreen) {
        window.level = .screenSaver
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
    }

    /**
     * @brief Quartz ID for a display, used to keep one window tied to that display.
     * @param screen Display to identify.
     * @return The display ID, or nil if macOS did not provide one.
     */
    private func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(number.uint32Value)
    }

    /**
     * @brief Adds a window when a display is connected while the rest is up.
     */
    private func observeScreens() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.didFinish else {
                    return
                }
                self.coverConnectedScreens(animated: true)
            }
        }
    }

    /**
     * @brief Closes every display together after the stopwatch and the closing hold.
     * @param startedAt Stopwatch start.
     * @param duration Stopwatch length, in seconds.
     */
    private func scheduleCompletion(startedAt: Date, duration: TimeInterval) {
        completionTask?.cancel()
        let dismissAt = startedAt.addingTimeInterval(duration + BreakTiming.completionHold)
        completionTask = Task { @MainActor in
            let remaining = dismissAt.timeIntervalSinceNow
            if remaining > 0 {
                do {
                    try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else {
                return
            }
            self.finish(.completed)
        }
    }

    /**
     * @brief Closes the rest scene.
     * @param reason Why it is closing.
     */
    func dismiss(reason: BreakEndReason) {
        finish(reason)
    }

    /**
     * @brief Builds one full-screen panel.
     * @param screen Display to cover.
     * @param startedAt Shared stopwatch start, so every display shows the same time.
     * @param duration Stopwatch length, in seconds.
     * @param style Which rest copy to show.
     * @param today Today's counts.
     * @param week This week's counts.
     * @param reportsCompletion When true, this display tells the controller the minute is over.
     * @return A window that is not yet on screen.
     */
    private func makePanel(
        on screen: NSScreen,
        startedAt: Date,
        duration: TimeInterval,
        style: RestStyle,
        today: DayTally,
        week: DayTally,
        reportsCompletion: Bool
    ) -> NSWindow {
        let panel = KeyableWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.hasShadow = false
        panel.isOpaque = true
        panel.backgroundColor = NSColor(srgbRed: 0.03, green: 0.025, blue: 0.05, alpha: 1)
        panel.title = "Eye Break"
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.setFrame(screen.frame, display: true)

        let view = BreakScreenView(
            startedAt: startedAt,
            duration: duration,
            style: style,
            today: today,
            week: week,
            reportsCompletion: reportsCompletion,
            onSkip: { [weak self] in
                self?.finish(.skipped)
            },
            onSnooze: { [weak self] seconds in
                self?.finish(.snoozed(seconds))
            },
            onComplete: { [weak self] in
                self?.finish(.completed)
            }
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = panel.contentView?.bounds ?? screen.frame
        hosting.autoresizingMask = [.width, .height]
        hosting.setAccessibilityRole(.group)
        hosting.setAccessibilityLabel("Eye break. Pause your work and rest your eyes.")
        panel.contentView = hosting
        return panel
    }

    /**
     * @brief Display under the pointer, or the main display.
     * @param screens Displays to search.
     * @return The display that owns the completion timer.
     */
    private func activeScreen(among screens: [NSScreen]) -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let match = screens.first(where: { $0.frame.contains(mouse) }) {
            return match
        }
        return NSScreen.main ?? screens.first
    }

    /**
     * @brief Turns the Escape key into Skip while the break is up.
     *
     * A local monitor only sees keys after the rest window is key, which
     * `claimKeyboardFocus()` arranges as soon as the cover appears.
     */
    private func installEscapeMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isEscape = event.keyCode == 53
            if isEscape {
                Task { @MainActor in
                    self?.finish(.skipped)
                }
                return nil
            }
            return event
        }
    }

    /**
     * @brief Plays a short chime when the minute is over, so looking away still has a cue to return.
     * @param startedAt Stopwatch start.
     * @param duration Stopwatch length, in seconds.
     */
    private func scheduleChime(startedAt: Date, duration: TimeInterval) {
        let delay = max(0, startedAt.addingTimeInterval(duration).timeIntervalSinceNow)
        chimeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, self.didFinish == false else {
                return
            }
            NSSound(named: "Glass")?.play()
        }
    }

    /**
     * @brief Fades the panels out, then reports the reason once.
     * @param reason Why the rest is ending.
     */
    private func finish(_ reason: BreakEndReason) {
        guard !didFinish else {
            return
        }
        didFinish = true
        chimeTask?.cancel()
        completionTask?.cancel()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }

        let panels = Array(covers.values)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reason == .interrupted ? 0.15 : 0.35
            for panel in panels {
                panel.animator().alphaValue = 0
            }
        }, completionHandler: {
            Task { @MainActor in
                self.closePanels()
                let previous = self.previousApp
                self.previousApp = nil
                self.onFinish?(reason)
                if previous?.bundleIdentifier != Bundle.main.bundleIdentifier {
                    previous?.activate()
                }
            }
        })
    }

    /**
     * @brief Removes every panel without animation.
     */
    private func closePanels() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        for panel in covers.values {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        covers.removeAll()
    }
}
