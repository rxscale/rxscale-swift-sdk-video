import AVFoundation
import Foundation
import Network
#if canImport(UIKit)
import UIKit
#endif

/// What the screen needs from the device. The screen calls each of them on the main actor.
struct VideoCallServices {
    var now: @MainActor () -> Date
    var isOnline: @MainActor () async -> Bool
    /// Whether the patient allows `media`; asks when they have not answered yet.
    var requestAccess: @MainActor (CallMedia) async -> Bool
    var openSettings: @MainActor () -> Void
    /// Keeps the video SDK's log lines out of the device log; `false` when that is not possible.
    var silenceVideoSDKLog: @MainActor () -> Bool
}

extension VideoCallServices {
    /// The device's clock, network, permissions and settings, and the video SDK's log.
    static var live: VideoCallServices {
        VideoCallServices(
            now: { Date() },
            isOnline: { await currentlyOnline() },
            requestAccess: { media in await requestMediaAccess(media) },
            openSettings: { openAppSettings() },
            silenceVideoSDKLog: { silenceJitsiLog() }
        )
    }
}

/// Whether a network path can carry the call. A path that first needs a connection to be set up
/// (`requiresConnection`) is not there yet.
func isOnline(_ status: NWPath.Status) -> Bool {
    status == .satisfied
}

private let connectivityQueue = DispatchQueue(label: "com.rxscale.video.connectivity")

/// How long the connection check waits for the path monitor's first report.
let connectionCheckTimeout: TimeInterval = 3

/// What the connection check found.
enum ConnectionCheck: Equatable {
    case online
    case offline
    /// The path monitor did not report in time.
    case noAnswer
}

/// Reports the device's network path: the first report comes as soon as it starts.
protocol PathMonitoring: AnyObject, Sendable {
    func start(queue: DispatchQueue, onStatus: @escaping @Sendable (NWPath.Status) -> Void)
    func cancel()
}

/// The system's path monitor.
final class SystemPathMonitor: PathMonitoring, @unchecked Sendable {
    private let monitor = NWPathMonitor()

    func start(queue: DispatchQueue, onStatus: @escaping @Sendable (NWPath.Status) -> Void) {
        monitor.pathUpdateHandler = { path in
            onStatus(path.status)
        }
        monitor.start(queue: queue)
    }

    func cancel() {
        monitor.pathUpdateHandler = nil
        monitor.cancel()
    }
}

/// The device's network path now: the monitor's first report, or `.noAnswer` when it does not
/// report within `timeout`. Either way the monitor is stopped, and the answer comes once.
func checkConnection(
    monitor: PathMonitoring = SystemPathMonitor(),
    timeout: TimeInterval = connectionCheckTimeout
) async -> ConnectionCheck {
    await withCheckedContinuation { (continuation: CheckedContinuation<ConnectionCheck, Never>) in
        let first = FirstAnswer()
        let finish: @Sendable (ConnectionCheck) -> Void = { check in
            guard first.claim() else {
                return
            }
            monitor.cancel()
            continuation.resume(returning: check)
        }
        monitor.start(queue: connectivityQueue) { status in
            finish(isOnline(status) ? .online : .offline)
        }
        connectivityQueue.asyncAfter(deadline: .now() + timeout) {
            finish(.noAnswer)
        }
    }
}

/// Whether the call may start as far as the connection goes. A check without an answer does not
/// hold the patient back: the call starts. If there is no connection after all, the video SDK
/// shows its own connection screen, or it ends the call before a conference exists, which the
/// screen reports as `.left`; it does not report `.offline` then.
func allowsCall(_ check: ConnectionCheck) -> Bool {
    check != .offline
}

/// `allowsCall` for the connection now.
func currentlyOnline() async -> Bool {
    allowsCall(await checkConnection())
}

/// True for the first caller only, from any thread.
private final class FirstAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var answered = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if answered {
            return false
        }
        answered = true
        return true
    }
}

/// The camera or the microphone.
enum CallMedia: Hashable, Sendable {
    case camera
    case microphone

    var mediaType: AVMediaType {
        switch self {
        case .camera:
            return .video
        case .microphone:
            return .audio
        }
    }
}

/// The patient's answer about one medium.
enum MediaAccess: Hashable {
    case granted
    case denied
    /// Not asked yet: iOS shows its dialog once.
    case undetermined
}

func mediaAccess(_ status: AVAuthorizationStatus) -> MediaAccess {
    switch status {
    case .authorized:
        return .granted
    case .notDetermined:
        return .undetermined
    case .denied, .restricted:
        return .denied
    @unknown default:
        return .denied
    }
}

/// The access to use: the answer the patient gave, or a new one from `ask` when they have not
/// answered yet. After a denial, only the settings can allow it.
func resolvedAccess(_ current: MediaAccess, ask: () async -> Bool) async -> Bool {
    switch current {
    case .granted:
        return true
    case .denied:
        return false
    case .undetermined:
        return await ask()
    }
}

/// Whether the patient allows `media`; shows iOS's dialog when they have not answered yet.
func requestMediaAccess(_ media: CallMedia) async -> Bool {
    let type = media.mediaType
    return await resolvedAccess(mediaAccess(AVCaptureDevice.authorizationStatus(for: type))) {
        await AVCaptureDevice.requestAccess(for: type)
    }
}

/// The app's page in the Settings app, where the patient can allow the camera and the microphone.
@MainActor
func openAppSettings() {
    #if canImport(UIKit)
    guard let url = URL(string: UIApplication.openSettingsURLString) else {
        return
    }
    UIApplication.shared.open(url)
    #endif
}
