import CoreGraphics
import Foundation

/**
 * @brief Reads whether the session is locked.
 *
 * A locked screen must not be covered, or the password field would be unreachable.
 */
enum ScreenState {
    /**
     * @brief True when the login window is locking this session.
     */
    static func isLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as NSDictionary? else {
            return false
        }
        let locked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        return locked
    }
}
