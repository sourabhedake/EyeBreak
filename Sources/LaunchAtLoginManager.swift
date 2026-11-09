import AppKit
import Foundation
import ServiceManagement

/**
 * @brief Turns Eye Break into a login item so the menu bar app starts by itself.
 */
enum LaunchAtLoginManager {
    /// @brief Whether the user wants Eye Break to launch at login. Defaults to on.
    private static let desiredKey = "launchAtLoginDesired"

    /**
     * @brief Whether macOS is set to open Eye Break at login.
     */
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /**
     * @brief Whether the user still has to approve the login item in System Settings.
     */
    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    /**
     * @brief Registers or removes the login item so it matches the saved choice.
     *
     * The first launch turns the login item on. Later launches repair it if the
     * app was reinstalled, and they leave it off when the user has switched it off.
     * A pending System Settings approval is not requested again.
     */
    static func applyDesiredState() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: desiredKey) == nil {
            defaults.set(true, forKey: desiredKey)
        }
        guard defaults.bool(forKey: desiredKey) else {
            return
        }
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval:
            return
        default:
            if let error = setEnabled(true) {
                eyeLog("could not turn on start at login: \(error)")
            }
        }
    }

    /**
     * @brief Saves the login choice and asks macOS to match it.
     * @param enabled Pass true to launch at login.
     * @return Nil on success, or a short reason the change failed.
     */
    @discardableResult
    static func setDesired(_ enabled: Bool) -> String? {
        UserDefaults.standard.set(enabled, forKey: desiredKey)
        return setEnabled(enabled)
    }

    /**
     * @brief Turns the login item on or off.
     * @param enabled Pass true to launch at login.
     * @return Nil on success, or a short reason the change failed.
     */
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /**
     * @brief Opens the Login Items pane so a pending approval can be confirmed.
     */
    static func openLoginItemsSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
