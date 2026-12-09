import AppKit

/**
 * @brief Menu-bar eye icon and the menu that configures breaks.
 */
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    /// @brief Scheduler controlled by the menu.
    private let coordinator: BreakCoordinator

    /// @brief Update check shown from the menu.
    private let updates: UpdateManager

    /// @brief Icon shown on the system menu bar.
    private let statusItem: NSStatusItem

    /// @brief Refreshes the tooltip while a break is counting down off screen.
    private var tooltipTimer: Timer?

    /// @brief Menu-bar rank. The default is 1000. A higher rank sits further right and is hidden later.
    private static let menuBarPriority: Int64 = 2500

    /// @brief Rank used when the menu bar runs out of room. Higher values stay on screen longer.
    private static let overflowPriority: Int32 = 2000

    /**
     * @brief Creates the status item and keeps it for the life of the app.
     * @param coordinator Schedule the menu reads and updates.
     * @param updates Update check opened from the menu.
     */
    init(coordinator: BreakCoordinator, updates: UpdateManager) {
        self.coordinator = coordinator
        self.updates = updates
        statusItem = Self.makeStatusItem()
        super.init()
        configureStatusItem()
    }

    /**
     * @brief Creates the menu-bar icon toward the right, so a crowded bar hides it later.
     * @return The status item to keep for the life of the app.
     */
    private static func makeStatusItem() -> NSStatusItem {
        let bar = NSStatusBar.system
        let selector = NSSelectorFromString("_statusItemWithLength:withPriority:")
        let item: NSStatusItem
        if bar.responds(to: selector) {
            typealias Create = @convention(c) (AnyObject, Selector, Double, Int64) -> NSStatusItem
            let imp = unsafeBitCast(bar.method(for: selector), to: Create.self)
            item = imp(bar, selector, Double(NSStatusItem.squareLength), menuBarPriority)
        } else {
            item = bar.statusItem(withLength: NSStatusItem.squareLength)
        }
        item.autosaveName = "EyeBreak"
        item.isVisible = true
        let clear = NSSelectorFromString("_clearAutosavedPreferredPosition")
        if item.responds(to: clear) {
            item.perform(clear)
        }
        let overflow = NSSelectorFromString("_setOverflowSpecifierPriority:")
        if item.responds(to: overflow) {
            typealias SetOverflow = @convention(c) (AnyObject, Selector, Int32) -> Void
            let imp = unsafeBitCast(item.method(for: overflow), to: SetOverflow.self)
            imp(item, overflow, overflowPriority)
        }
        return item
    }

    /**
     * @brief Updates the icon and tooltip to match pause state.
     */
    func refreshAppearance() {
        guard let button = statusItem.button else {
            return
        }
        let symbol = coordinator.isPaused ? "eye.slash" : "eye"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Eye Break")
        image?.isTemplate = true
        image?.size = NSSize(width: 16, height: 16)
        button.image = image
        button.toolTip = coordinator.nextBreakDescription
    }

    /**
     * @brief Installs the icon, the menu, and a slow tooltip refresh.
     */
    private func configureStatusItem() {
        refreshAppearance()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshAppearance()
            }
        }
        tooltipTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /**
     * @brief Rebuilds the menu so the countdown and checkmarks are current.
     * @param menu Menu that is about to open.
     */
    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        refreshAppearance()

        let header = NSMenuItem.sectionHeader(title: "Eye Break")
        menu.addItem(header)

        let status = NSMenuItem(title: coordinator.nextBreakDescription, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        let takeBreak = NSMenuItem(
            title: "Take a Break Now",
            action: #selector(takeBreakNow(_:)),
            keyEquivalent: ""
        )
        takeBreak.target = self
        menu.addItem(takeBreak)

        let snooze = NSMenuItem(title: "Snooze", action: nil, keyEquivalent: "")
        snooze.submenu = snoozeMenu()
        menu.addItem(snooze)

        menu.addItem(.separator())

        let everyTitle = intervalTitle(seconds: coordinator.intervalSeconds)
        let every = NSMenuItem(title: everyTitle, action: nil, keyEquivalent: "")
        every.submenu = intervalMenu()
        menu.addItem(every)

        let duration = NSMenuItem(title: breakDurationTitle(), action: nil, keyEquivalent: "")
        duration.submenu = breakDurationMenu()
        menu.addItem(duration)

        let twenty = NSMenuItem(
            title: "20-20-20",
            action: #selector(toggleTwenty(_:)),
            keyEquivalent: ""
        )
        twenty.target = self
        twenty.state = coordinator.usesTwentyTwentyTwenty ? .on : .off
        menu.addItem(twenty)

        let login = NSMenuItem(
            title: LaunchAtLoginManager.requiresApproval ? "Start at Login…" : "Start at Login",
            action: #selector(toggleLogin(_:)),
            keyEquivalent: ""
        )
        login.target = self
        login.state = LaunchAtLoginManager.isEnabled ? .on : .off
        menu.addItem(login)

        let pause = NSMenuItem(
            title: coordinator.isPaused ? "Resume Reminders" : "Pause Reminders",
            action: #selector(togglePause(_:)),
            keyEquivalent: ""
        )
        pause.target = self
        menu.addItem(pause)

        menu.addItem(.separator())

        let update = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(checkForUpdates(_:)),
            keyEquivalent: ""
        )
        update.target = self
        menu.addItem(update)

        let quit = NSMenuItem(
            title: "Quit Eye Break",
            action: #selector(quit(_:)),
            keyEquivalent: "q"
        )
        quit.target = self
        menu.addItem(quit)

        let credit = NSMenuItem(title: AppSignature.credit, action: nil, keyEquivalent: "")
        credit.isEnabled = false
        menu.addItem(credit)
    }

    /**
     * @brief Builds the interval submenu, including a custom minute count.
     * @return A menu of presets plus Custom.
     */
    private func intervalMenu() -> NSMenu {
        let menu = NSMenu()
        for preset in BreakTiming.intervalPresets {
            let item = NSMenuItem(
                title: preset.title,
                action: #selector(selectInterval(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = NSNumber(value: preset.seconds)
            item.state = preset.seconds == coordinator.intervalSeconds ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let custom = NSMenuItem(
            title: "Custom…",
            action: #selector(customInterval(_:)),
            keyEquivalent: ""
        )
        custom.target = self
        let matchesPreset = BreakTiming.intervalPresets.contains { $0.seconds == coordinator.intervalSeconds }
        if !matchesPreset {
            custom.state = .on
        }
        menu.addItem(custom)
        return menu
    }

    /**
     * @brief Builds the rest-length submenu.
     * @return Presets from five seconds to five minutes.
     */
    private func breakDurationMenu() -> NSMenu {
        let menu = NSMenu()
        let current = coordinator.breakDuration
        for preset in BreakTiming.breakDurationPresets {
            let item = NSMenuItem(
                title: preset.title,
                action: #selector(selectBreakDuration(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = NSNumber(value: preset.seconds)
            item.state = preset.seconds == current ? .on : .off
            menu.addItem(item)
        }
        if coordinator.usesTwentyTwentyTwenty {
            let twenty = NSMenuItem(
                title: "20 seconds",
                action: nil,
                keyEquivalent: ""
            )
            twenty.state = .on
            twenty.isEnabled = false
            menu.insertItem(twenty, at: 0)
            menu.insertItem(.separator(), at: 1)
            for item in menu.items where item.action != nil {
                item.state = .off
            }
        }
        return menu
    }

    /**
     * @brief Menu title for the current rest length.
     * @return A label such as "Break for 1 minute".
     */
    private func breakDurationTitle() -> String {
        let seconds = coordinator.breakDuration
        if coordinator.usesTwentyTwentyTwenty {
            return "Break for 20 seconds"
        }
        if let preset = BreakTiming.breakDurationPresets.first(where: { $0.seconds == seconds }) {
            return "Break for \(preset.title)"
        }
        return "Break for \(Self.formatDuration(seconds: Int(seconds)))"
    }

    /**
     * @brief Formats a rest length for a menu title that has no matching preset.
     * @param seconds Whole seconds to format.
     * @return A short phrase such as "45 seconds" or "3 minutes".
     */
    private static func formatDuration(seconds: Int) -> String {
        if seconds < 60 {
            return "\(seconds) seconds"
        }
        let minutes = seconds / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /**
     * @brief Builds the snooze submenu.
     * @return Five and ten minute choices.
     */
    private func snoozeMenu() -> NSMenu {
        let menu = NSMenu()
        let choices: [(title: String, seconds: TimeInterval)] = [
            ("5 minutes", BreakTiming.snoozeShort),
            ("10 minutes", BreakTiming.snoozeLong)
        ]
        for choice in choices {
            let item = NSMenuItem(
                title: choice.title,
                action: #selector(snooze(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = NSNumber(value: choice.seconds)
            menu.addItem(item)
        }
        return menu
    }

    /**
     * @brief Menu title for the current interval.
     * @param seconds Current gap between breaks.
     * @return A label such as "Every 1 hour".
     */
    private func intervalTitle(seconds: TimeInterval) -> String {
        if let preset = BreakTiming.intervalPresets.first(where: { $0.seconds == seconds }) {
            return "Every \(preset.title)"
        }
        let minutes = max(1, Int((seconds / 60).rounded()))
        return "Every \(minutes) minutes"
    }

    /**
     * @brief Shows the full-screen rest immediately.
     * @param sender The menu item that was clicked.
     */
    @objc private func takeBreakNow(_ sender: Any?) {
        coordinator.takeBreakNow()
    }

    /**
     * @brief Postpones the next rest.
     * @param sender The menu item whose represented object is the delay in seconds.
     */
    @objc private func snooze(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else {
            return
        }
        coordinator.snooze(for: number.doubleValue)
    }

    /**
     * @brief Toggles the optional 20-20-20 schedule.
     * @param sender The menu item that was clicked.
     */
    @objc private func toggleTwenty(_ sender: NSMenuItem) {
        coordinator.setTwentyTwentyTwenty(!coordinator.usesTwentyTwentyTwenty)
        sender.state = coordinator.usesTwentyTwentyTwenty ? .on : .off
    }

    /**
     * @brief Applies a preset interval.
     * @param sender The menu item whose represented object is the interval in seconds.
     */
    @objc private func selectInterval(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else {
            return
        }
        coordinator.setInterval(number.doubleValue)
    }

    /**
     * @brief Applies a preset rest length.
     * @param sender The menu item whose represented object is the duration in seconds.
     */
    @objc private func selectBreakDuration(_ sender: NSMenuItem) {
        guard let number = sender.representedObject as? NSNumber else {
            return
        }
        coordinator.setBreakDuration(number.doubleValue)
    }

    /**
     * @brief Asks for a custom interval in minutes.
     * @param sender The menu item that was clicked.
     */
    @objc private func customInterval(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Minutes between breaks"
        alert.informativeText = "Eye Break will cover the screen after this many minutes. Change Break for to set how long the rest lasts."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = String(max(1, Int((coordinator.intervalSeconds / 60).rounded())))
        field.placeholderString = "60"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.level = .floating
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }
        let minutes = Int(field.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0
        guard minutes >= 1, minutes <= 240 else {
            showMessage("Enter a number of minutes from 1 to 240.")
            return
        }
        coordinator.setInterval(TimeInterval(minutes * 60))
    }

    /**
     * @brief Toggles launch at login, or opens System Settings if macOS is waiting for approval.
     * @param sender The menu item that was clicked.
     */
    @objc private func toggleLogin(_ sender: NSMenuItem) {
        if LaunchAtLoginManager.requiresApproval {
            LaunchAtLoginManager.openLoginItemsSettings()
            return
        }
        let enable = !LaunchAtLoginManager.isEnabled
        if let error = LaunchAtLoginManager.setDesired(enable) {
            showMessage(error)
            return
        }
        if enable && LaunchAtLoginManager.requiresApproval {
            LaunchAtLoginManager.openLoginItemsSettings()
        }
        sender.state = LaunchAtLoginManager.isEnabled ? .on : .off
    }

    /**
     * @brief Pauses or resumes the hourly popup.
     * @param sender The menu item that was clicked.
     */
    @objc private func togglePause(_ sender: Any?) {
        coordinator.setPaused(!coordinator.isPaused)
    }

    /**
     * @brief Checks the internal disk image and asks before installing a newer build.
     * @param sender The menu item that was clicked.
     */
    @objc private func checkForUpdates(_ sender: Any?) {
        updates.check(interactive: true)
    }

    /**
     * @brief Quits Eye Break.
     * @param sender The menu item that was clicked.
     */
    @objc private func quit(_ sender: Any?) {
        NSApp.terminate(nil)
    }

    /**
     * @brief Shows a short alert for a menu action that could not finish.
     * @param text Message body.
     */
    private func showMessage(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Eye Break"
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }
}
