import AppKit
import Darwin
import Foundation

/**
 * @brief Process entry point.
 *
 * `NSApplicationMain` would look for a storyboard delegate and never create this object,
 * so the app installs its own delegate and then runs the event loop.
 */
@main
@MainActor
enum EyeBreakMain {
    /**
     * @brief Starts the application on the main thread.
     */
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        setvbuf(stderr, nil, _IONBF, 0)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

/**
 * @brief Starts the menu-bar eye break and keeps the process awake enough to time it.
 */
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// @brief Schedule and full-screen presentation.
    private let coordinator = BreakCoordinator()

    /// @brief Menu-bar icon. Held here so the status item is not released.
    private var menuBar: MenuBarController?

    /// @brief Checks the internal disk image for a newer signed build.
    private let updates = UpdateManager()

    /// @brief Keeps the process from being suspended by App Nap while the Mac itself may still sleep.
    private var activityToken: NSObjectProtocol?

    /**
     * @brief Hides the Dock icon, starts the schedule, and turns on launch at login the first time.
     * @param notification Launch notification from AppKit.
     */
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let bundleID = Bundle.main.bundleIdentifier ?? "com.sourabhedake.EyeBreak"
        let alreadyRunning = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if alreadyRunning {
            eyeLog("already running, exiting")
            NSApp.terminate(nil)
            return
        }

        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Scheduling eye breaks"
        )

        let menu = MenuBarController(coordinator: coordinator, updates: updates)
        menuBar = menu
        coordinator.onScheduleChanged = { [weak self] in
            self?.menuBar?.refreshAppearance()
        }
        updates.isBusy = { [weak coordinator] in
            coordinator?.isPresenting == true
        }
        coordinator.onIdle = { [weak updates] in
            updates?.showPendingOffer()
        }
        updates.start()

        let presentImmediately = CommandLine.arguments.contains("--break-now")
        coordinator.start(presentImmediately: presentImmediately)
        LaunchAtLoginManager.applyDesiredState()
        menu.refreshAppearance()
        eyeLog("running. \(coordinator.nextBreakDescription). Start at login: \(LaunchAtLoginManager.isEnabled).")
    }

    /**
     * @brief Opts into secure state restoration to satisfy AppKit.
     * @param app The shared application.
     * @return True so windows are not restored with the older API.
     */
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /**
     * @brief Ends the App Nap assertion.
     * @param notification Termination notification from AppKit.
     */
    func applicationWillTerminate(_ notification: Notification) {
        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
    }
}
