import AppKit
import Foundation

/**
 * @brief A published Eye Break build.
 */
struct AppRelease: Equatable {
    /// @brief Marketing version, such as "1.1".
    let shortVersion: String

    /// @brief Build number from CFBundleVersion.
    let build: Int
}

/**
 * @brief Orders Eye Break versions.
 */
enum VersionOrdering {
    /**
     * @brief True when the remote build should replace the local one.
     * @param remote Build read from the downloaded disk image.
     * @param local Build that is running.
     * @return True when remote is strictly newer.
     */
    static func isNewer(_ remote: AppRelease, than local: AppRelease) -> Bool {
        let compared = compare(remote.shortVersion, local.shortVersion)
        if compared != 0 {
            return compared > 0
        }
        return remote.build > local.build
    }

    /**
     * @brief Compares dotted version strings.
     * @param lhs Left version.
     * @param rhs Right version.
     * @return Negative when lhs is older, positive when it is newer, otherwise zero.
     */
    private static func compare(_ lhs: String, _ rhs: String) -> Int {
        let left = parts(lhs)
        let right = parts(rhs)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b {
                return a < b ? -1 : 1
            }
        }
        return 0
    }

    /**
     * @brief Splits a version into numbers, ignoring a leading v.
     * @param version Text such as "v1.1" or "1.10".
     * @return Numeric components.
     */
    private static func parts(_ version: String) -> [Int] {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("v") {
            text.removeFirst()
        }
        return text.split(separator: ".").map { Int($0) ?? 0 }
    }
}

/**
 * @brief Why an update check or install stopped.
 */
private enum UpdateFailure: Error {
    /// @brief The disk image could not be downloaded.
    case download
    /// @brief The disk image could not be opened.
    case diskImage
    /// @brief The disk image did not contain an app.
    case missingApp
    /// @brief The app was not signed by the expected Developer ID.
    case signature
    /// @brief Eye Break is running from a folder that cannot be replaced.
    case notWritable
    /// @brief The staged copy could not be prepared.
    case stage
}

/**
 * @brief Checks the internal Eye Break disk image and installs a newer signed copy after confirmation.
 *
 * The package is always http://10.172.130.104/public/EyeBreak.dmg. A check downloads it,
 * reads the version inside, and leaves the app alone unless that version is newer.
 */
@MainActor
final class UpdateManager {
    /// @brief Disk image that holds the latest Eye Break package.
    nonisolated static let packageURL = URL(string: "http://10.172.130.104/public/EyeBreak.dmg")!

    /// @brief Developer ID that a downloaded app must carry.
    private nonisolated static let requiredAuthority = "Developer ID Application: Sourabh Edake (3HZYXA495C)"

    /// @brief How long to wait after launch before the first quiet check.
    private static let launchDelay: TimeInterval = 8

    /// @brief How often a quiet check repeats.
    private static let repeatInterval: TimeInterval = 6 * 60 * 60

    /// @brief Version the user already postponed.
    private static let declinedKey = "declinedUpdateVersion"

    /// @brief True while a download is in progress.
    private var isChecking = false

    /// @brief Newer package waiting until the rest screen closes.
    private var pending: RemotePackage?

    /// @brief Repeats the quiet check.
    private var timer: Timer?

    /// @brief True when a rest screen is up, so the confirmation waits.
    var isBusy: () -> Bool = { false }

    /**
     * @brief Starts the quiet check and its repeat.
     */
    func start() {
        let work = DispatchWorkItem { [weak self] in
            self?.check(interactive: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchDelay, execute: work)
        let timer = Timer(timeInterval: Self.repeatInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.check(interactive: false)
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /**
     * @brief Shows a postponed update once the rest screen has closed.
     */
    func showPendingOffer() {
        guard let pending, !isBusy() else {
            return
        }
        self.pending = nil
        offer(pending)
    }

    /**
     * @brief Looks for a newer package.
     * @param interactive When true, the result is always shown, including "already current".
     */
    func check(interactive: Bool) {
        guard !isChecking else {
            return
        }
        isChecking = true
        Task {
            let outcome = await Self.inspectRemote()
            self.isChecking = false
            self.handle(outcome, interactive: interactive)
        }
    }

    /**
     * @brief Reacts to a finished check.
     * @param outcome The remote package, or why it could not be read.
     * @param interactive When true, a current or failed check still shows an alert.
     */
    private func handle(_ outcome: Result<RemotePackage, UpdateFailure>, interactive: Bool) {
        switch outcome {
        case .failure(let failure):
            eyeLog("update check failed: \(failure)")
            if interactive {
                showMessage("Eye Break could not check for an update.")
            }
        case .success(let remote):
            let local = Self.localRelease()
            guard VersionOrdering.isNewer(remote.release, than: local) else {
                eyeLog("update \(remote.release.shortVersion) is not newer than \(local.shortVersion).")
                try? FileManager.default.removeItem(at: remote.diskImage)
                if interactive {
                    showMessage("Eye Break \(local.shortVersion) is already the latest version.")
                }
                return
            }
            let declined = UserDefaults.standard.string(forKey: Self.declinedKey)
            if !interactive, declined == Self.identity(remote.release) {
                try? FileManager.default.removeItem(at: remote.diskImage)
                return
            }
            if isBusy() {
                if let previous = pending {
                    try? FileManager.default.removeItem(at: previous.diskImage)
                }
                pending = remote
                eyeLog("update \(remote.release.shortVersion) is waiting until the break ends.")
                return
            }
            offer(remote)
        }
    }

    /**
     * @brief Asks before installing a downloaded package.
     * @param remote Newer package on disk.
     */
    private func offer(_ remote: RemotePackage) {
        let alert = NSAlert()
        alert.messageText = "Update Eye Break to \(remote.release.shortVersion)?"
        alert.informativeText = "The new version will be installed and Eye Break will reopen. You can keep using \(Self.localRelease().shortVersion) for now."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            install(remote)
            return
        }
        UserDefaults.standard.set(Self.identity(remote.release), forKey: Self.declinedKey)
        try? FileManager.default.removeItem(at: remote.diskImage)
    }

    /**
     * @brief Replaces the running app with the downloaded one, then relaunches.
     * @param remote Package the user agreed to install.
     */
    private func install(_ remote: RemotePackage) {
        do {
            let staged = try Self.stageVerifiedApp(from: remote.diskImage)
            try Self.scheduleRelaunch(replacingWith: staged)
            eyeLog("installing \(remote.release.shortVersion).")
            NSApp.terminate(nil)
        } catch UpdateFailure.signature {
            showMessage("The downloaded Eye Break is not signed by Sourabh Edake, so it was not installed.")
        } catch UpdateFailure.notWritable {
            showMessage("Move Eye Break into your Applications folder before updating it.")
        } catch {
            showMessage("Eye Break could not install the update.")
        }
    }

    /**
     * @brief Shows a short alert.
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

    /**
     * @brief The version of the running app.
     * @return Short version and build number.
     */
    private static func localRelease() -> AppRelease {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let buildText = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return AppRelease(shortVersion: short, build: Int(buildText) ?? 0)
    }

    /**
     * @brief Stable name for a build, so postponing 1.1 does not hide a later 1.1 build.
     * @param release Build to name.
     * @return A string such as "1.1.2".
     */
    private static func identity(_ release: AppRelease) -> String {
        "\(release.shortVersion).\(release.build)"
    }

    /**
     * @brief Downloads the package and reads the app version inside it.
     * @return The package, or why it could not be read.
     */
    private nonisolated static func inspectRemote() async -> Result<RemotePackage, UpdateFailure> {
        let diskImage = FileManager.default.temporaryDirectory
            .appendingPathComponent("EyeBreak-update-\(UUID().uuidString).dmg")
        do {
            let (bytes, response) = try await URLSession.shared.data(from: packageURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !bytes.isEmpty else {
                return .failure(.download)
            }
            try bytes.write(to: diskImage, options: .atomic)
            let release = try readRelease(from: diskImage)
            return .success(RemotePackage(release: release, diskImage: diskImage))
        } catch let failure as UpdateFailure {
            try? FileManager.default.removeItem(at: diskImage)
            return .failure(failure)
        } catch {
            try? FileManager.default.removeItem(at: diskImage)
            return .failure(.download)
        }
    }

    /**
     * @brief Mounts a disk image and reads the Eye Break version inside.
     * @param diskImage Downloaded package.
     * @return The version, after the image has been ejected.
     */
    private nonisolated static func readRelease(from diskImage: URL) throws -> AppRelease {
        let mount = try attach(diskImage)
        defer { detach(mount) }
        guard let app = application(in: mount) else {
            throw UpdateFailure.missingApp
        }
        return try release(in: app)
    }

    /**
     * @brief Copies a signed app out of the disk image so the image can be ejected.
     * @param diskImage Downloaded package.
     * @return The staged app.
     */
    private nonisolated static func stageVerifiedApp(from diskImage: URL) throws -> URL {
        let destination = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: destination.deletingLastPathComponent().path) else {
            throw UpdateFailure.notWritable
        }
        let mount = try attach(diskImage)
        defer {
            detach(mount)
            try? FileManager.default.removeItem(at: diskImage)
        }
        guard let app = application(in: mount) else {
            throw UpdateFailure.missingApp
        }
        guard signatureIsTrusted(app) else {
            throw UpdateFailure.signature
        }
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("EyeBreak-staged-\(UUID().uuidString).app")
        let result = run("/usr/bin/ditto", [app.path, staged.path])
        guard result.status == 0 else {
            throw UpdateFailure.stage
        }
        guard signatureIsTrusted(staged) else {
            try? FileManager.default.removeItem(at: staged)
            throw UpdateFailure.signature
        }
        return staged
    }

    /**
     * @brief Waits until this process exits, then swaps in the staged app and opens it.
     * @param staged Verified app waiting in a temporary folder.
     */
    private nonisolated static func scheduleRelaunch(replacingWith staged: URL) throws {
        let destination = Bundle.main.bundleURL
        let script = FileManager.default.temporaryDirectory
            .appendingPathComponent("EyeBreak-relaunch-\(UUID().uuidString).sh")
        let body = """
        #!/bin/bash
        pid="$1"
        src="$2"
        dest="$3"
        while kill -0 "$pid" 2>/dev/null; do
          sleep 0.2
        done
        staged="${dest}.update"
        rm -rf "$staged"
        if ditto "$src" "$staged"; then
          rm -rf "$dest"
          mv "$staged" "$dest"
          open "$dest"
        fi
        rm -rf "$src"
        rm -f "$0"
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            "-c",
            "nohup \"$1\" \"$2\" \"$3\" \"$4\" >/dev/null 2>&1 &",
            "eye-break-update",
            script.path,
            String(ProcessInfo.processInfo.processIdentifier),
            staged.path,
            destination.path
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
    }

    /**
     * @brief Mounts a disk image without showing it in Finder.
     * @param diskImage Package to mount.
     * @return The mount point.
     */
    private nonisolated static func attach(_ diskImage: URL) throws -> URL {
        let result = run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-plist", diskImage.path])
        guard result.status == 0, let data = result.stdout.data(using: .utf8) else {
            throw UpdateFailure.diskImage
        }
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw UpdateFailure.diskImage
        }
        guard let mount = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw UpdateFailure.diskImage
        }
        return URL(fileURLWithPath: mount, isDirectory: true)
    }

    /**
     * @brief Ejects a mounted disk image.
     * @param mount Mount point returned by hdiutil.
     */
    private nonisolated static func detach(_ mount: URL) {
        _ = run("/usr/bin/hdiutil", ["detach", mount.path])
    }

    /**
     * @brief Finds the application at the top of a mounted volume.
     * @param mount Volume root.
     * @return The app bundle, or nil.
     */
    private nonisolated static func application(in mount: URL) -> URL? {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: mount,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return children.first { $0.pathExtension == "app" }
    }

    /**
     * @brief Reads the version from an app bundle.
     * @param app App to read.
     * @return Short version and build number.
     */
    private nonisolated static func release(in app: URL) throws -> AppRelease {
        let plistURL = app.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: plistURL),
              let short = plist["CFBundleShortVersionString"] as? String else {
            throw UpdateFailure.missingApp
        }
        let build = Int(plist["CFBundleVersion"] as? String ?? "") ?? 0
        return AppRelease(shortVersion: short, build: build)
    }

    /**
     * @brief True when the app is signed by the Eye Break Developer ID.
     * @param app App to check.
     * @return True when verify succeeds and the authority matches.
     */
    private nonisolated static func signatureIsTrusted(_ app: URL) -> Bool {
        let verified = run("/usr/bin/codesign", ["--verify", "--strict", app.path])
        guard verified.status == 0 else {
            return false
        }
        let details = run("/usr/bin/codesign", ["-dv", "--verbose=4", app.path])
        return details.stderr.contains(requiredAuthority) || details.stdout.contains(requiredAuthority)
    }

    /**
     * @brief Runs a command and collects both outputs.
     * @param launch Absolute path of the executable.
     * @param arguments Arguments, not including the executable.
     * @return Status and captured text.
     */
    private nonisolated static func run(_ launch: String, _ arguments: [String]) -> CommandOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch)
        process.arguments = arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            return CommandOutput(status: 1, stdout: "", stderr: "")
        }
        process.waitUntilExit()
        let stdout = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return CommandOutput(status: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}

/**
 * @brief A downloaded disk image whose version has been read.
 */
private struct RemotePackage {
    /// @brief Version inside the disk image.
    let release: AppRelease

    /// @brief Local copy of the disk image.
    let diskImage: URL
}

/**
 * @brief Text captured from a command.
 */
private struct CommandOutput {
    /// @brief Process exit status.
    let status: Int32

    /// @brief Standard output.
    let stdout: String

    /// @brief Standard error. codesign writes its details here.
    let stderr: String
}
