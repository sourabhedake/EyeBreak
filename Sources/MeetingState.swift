import AppKit
import CoreAudio
import CoreMediaIO
import Foundation

/**
 * @brief Why Eye Break is treating the Mac as busy in a call or a share.
 */
enum MeetingSignal: Equatable {
    /// @brief Nothing suggests a live meeting.
    case none
    /// @brief A call or huddle app is the frontmost application.
    case frontmostApp(String)
    /// @brief Some other app has the camera running.
    case camera
    /// @brief The screen is being captured.
    case screenCapture
    /// @brief A call app is running and the microphone is in use.
    case microphone

    /// @brief True when the full-screen rest should wait.
    var isLive: Bool {
        self != .none
    }
}

/**
 * @brief Detects a live meeting without asking for camera, microphone, or screen-recording permission.
 *
 * A dedicated call app in front, a running camera, a running screen capture, or a hot microphone
 * while Zoom, Teams, Webex, FaceTime, or Chime is open all count. Slack and Discord count only
 * when they are the frontmost app, so an idle chat client does not block the rest.
 */
enum MeetingState {
    /// @brief Apps that mean a call even when another window is in front, if the mic is hot.
    private static let callBundleIDs: Set<String> = [
        "us.zoom.xos",
        "com.microsoft.teams",
        "com.microsoft.teams2",
        "Cisco-Systems.Spark",
        "com.cisco.webexmeetingsapp",
        "com.webex.meetingmanager",
        "com.apple.FaceTime",
        "com.amazon.AmazonChime"
    ]

    /// @brief Chat apps that count only while they are in front.
    private static let huddleBundleIDs: Set<String> = [
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord"
    ]

    /**
     * @brief The current meeting signal, or none.
     * @return Why a break should wait, or `.none`.
     */
    static func signal() -> MeetingSignal {
        if let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           isMeetingApp(bundleID) {
            return .frontmostApp(bundleID)
        }
        if let capture = captureSignal() {
            return capture
        }
        if callAppIsRunning() && microphoneIsRunning() {
            return .microphone
        }
        return .none
    }

    /**
     * @brief True when a meeting, a share, or a hot camera should keep the rest off the screen.
     */
    static func isLive() -> Bool {
        signal().isLive
    }

    /**
     * @brief True for a call app or a huddle app.
     * @param bundleID Application identifier to test.
     * @return True when this app is one Eye Break treats as a meeting.
     */
    private static func isMeetingApp(_ bundleID: String) -> Bool {
        callBundleIDs.contains(bundleID) || huddleBundleIDs.contains(bundleID)
    }

    /**
     * @brief True when a dedicated call app is open, even if it is not in front.
     */
    private static func callAppIsRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            guard let bundleID = app.bundleIdentifier else {
                return false
            }
            return callBundleIDs.contains(bundleID)
        }
    }

    /**
     * @brief Camera or screen-capture device that another process is using.
     * @return `.camera`, `.screenCapture`, or nil when nothing is capturing.
     */
    private static func captureSignal() -> MeetingSignal? {
        allowScreenCaptureDevices()
        var sawCamera = false
        for device in cmioDevices() {
            guard deviceIsRunning(device) else {
                continue
            }
            if isScreenCaptureDevice(device) {
                return .screenCapture
            }
            sawCamera = true
        }
        return sawCamera ? .camera : nil
    }

    /**
     * @brief Builds a global CoreMediaIO property address.
     * @param selector Property to address. The framework exports these as integers.
     * @return An address on the global scope.
     */
    private static func cmioAddress(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(UInt32(selector)),
            mScope: CMIOObjectPropertyScope(UInt32(kCMIOObjectPropertyScopeGlobal)),
            mElement: CMIOObjectPropertyElement(UInt32(kCMIOObjectPropertyElementMain))
        )
    }

    /**
     * @brief Asks CoreMediaIO to include screen-capture devices in its device list.
     */
    private static func allowScreenCaptureDevices() {
        var address = cmioAddress(kCMIOHardwarePropertyAllowScreenCaptureDevices)
        var allow: UInt32 = 1
        CMIOObjectSetPropertyData(
            CMIOObjectID(kCMIOObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &allow
        )
    }

    /**
     * @brief Every CoreMediaIO device currently reported.
     * @return Device identifiers. Empty when the list cannot be read.
     */
    private static func cmioDevices() -> [CMIODeviceID] {
        var address = cmioAddress(kCMIOHardwarePropertyDevices)
        var dataSize: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        var used: UInt32 = 0
        let status = devices.withUnsafeMutableBufferPointer { buffer in
            CMIOObjectGetPropertyData(system, &address, 0, nil, dataSize, &used, buffer.baseAddress!)
        }
        guard status == noErr else {
            return []
        }
        return devices
    }

    /**
     * @brief True when any process has this capture device open.
     * @param device CoreMediaIO device to test.
     * @return True when the device is running somewhere.
     */
    private static func deviceIsRunning(_ device: CMIODeviceID) -> Bool {
        var address = cmioAddress(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        let status = CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &running)
        return status == noErr && running != 0
    }

    /**
     * @brief True for a display-capture device rather than a camera.
     * @param device CoreMediaIO device to test.
     * @return True when the device name or identifier looks like screen capture.
     */
    private static func isScreenCaptureDevice(_ device: CMIODeviceID) -> Bool {
        let label = (objectString(device, selector: kCMIODevicePropertyDeviceUID) ?? "")
            + " "
            + (objectString(device, selector: kCMIOObjectPropertyName) ?? "")
        let folded = label.lowercased()
        return folded.contains("screencapture") || folded.contains("screen capture") || folded.contains("display")
    }

    /**
     * @brief Reads a CFString property from a CoreMediaIO object.
     * @param object Object to read.
     * @param selector Property selector.
     * @return The string, or nil when the property is missing.
     */
    private static func objectString(_ object: CMIOObjectID, selector: Int) -> String? {
        var address = cmioAddress(selector)
        var name: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &name) { pointer in
            CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, pointer)
        }
        guard status == noErr, let name else {
            return nil
        }
        return name.takeRetainedValue() as String
    }

    /**
     * @brief True when an input device is capturing audio for some other app.
     */
    private static func microphoneIsRunning() -> Bool {
        for device in audioDevices() where hasInputStreams(device) && inputIsRunning(device) {
            return true
        }
        return false
    }

    /**
     * @brief Every audio device currently reported.
     * @return Device identifiers. Empty when the list cannot be read.
     */
    private static func audioDevices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        let status = devices.withUnsafeMutableBufferPointer { buffer in
            AudioObjectGetPropertyData(system, &address, 0, nil, &dataSize, buffer.baseAddress!)
        }
        guard status == noErr else {
            return []
        }
        return devices
    }

    /**
     * @brief True when the device has at least one input stream.
     * @param device Audio device to test.
     * @return True for a microphone or another input.
     */
    private static func hasInputStreams(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &dataSize) == noErr else {
            return false
        }
        return dataSize > 0
    }

    /**
     * @brief True when some process is recording from this input.
     * @param device Audio device to test.
     * @return True when the input is running somewhere.
     */
    private static func inputIsRunning(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running)
        return status == noErr && running != 0
    }
}
