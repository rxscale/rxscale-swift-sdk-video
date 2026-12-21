import Combine
import Foundation
@_spi(RxScaleInternal) import RxScaleCore

/// A call the screen started: its number on this screen, and what Jitsi starts it with.
struct ActiveCall: Equatable {
    let id: Int
    let conference: ConferenceDescription
}

/// What the call's view calls: Jitsi's events, and its own removal from the screen.
struct CallViewHandlers {
    let onEvent: @MainActor (RxVideoEvent) -> Void
    let onRemoved: @MainActor () -> Void
}

/// The state machine of `RxVideoCallView`: the pre-join checks, the permission requests, the call
/// and its events.
///
/// Every event reaches the app once: a start refusal when the screen appears once, however often
/// it appears; `.joined` once per call; and one end per call (`.left` or `.failed`), whether the
/// video SDK reports it or the call's view leaves the screen first. Events of an earlier call are
/// ignored.
///
/// Each change of state is announced to VoiceOver once, politely (`preJoinStatusLine`).
@MainActor
final class VideoCallModel: ObservableObject {
    @Published private(set) var phase: PreJoinPhase {
        didSet {
            announceStatusLine()
        }
    }
    /// The running call; `nil` before it starts and once it ended.
    @Published private(set) var call: ActiveCall?

    /// The room's title, or the default title when the room has none.
    let title: String

    private let payload: JoinPayload
    private let services: VideoCallServices
    private let logger: RxLogger?
    private let announce: @MainActor (String) -> Void
    private let bundle: Bundle
    private var onEvent: (RxVideoEvent) -> Void
    /// The status line VoiceOver heard last, or the first state's, which the screen shows from the
    /// start.
    private var announcedStatus: VideoText?
    private var startChecked = false
    private var checkingConnection = false
    private var callsStarted = 0
    private var joined = false

    /// - Parameters:
    ///   - announce: says a text to VoiceOver after what it is saying now.
    ///   - bundle: the texts of the announcements.
    init(
        payload: JoinPayload,
        fallbackTitle: String,
        services: VideoCallServices,
        logger: RxLogger?,
        announce: @escaping @MainActor (String) -> Void = announceForVoiceOver,
        bundle: Bundle = videoBundle,
        onEvent: @escaping (RxVideoEvent) -> Void
    ) {
        let first: PreJoinPhase = isTokenExpired(payload.token, now: services.now()) ? .tokenExpired : .ready
        self.payload = payload
        self.title = payload.displayTitle ?? fallbackTitle
        self.services = services
        self.logger = logger
        self.announce = announce
        self.bundle = bundle
        self.onEvent = onEvent
        self.announcedStatus = preJoinStatusLine(first)
        self._phase = Published(initialValue: first)
        self._call = Published(initialValue: nil)
    }

    /// Hands the next events to `handler`: the app's latest closure.
    func setEventHandler(_ handler: @escaping (RxVideoEvent) -> Void) {
        onEvent = handler
    }

    /// The screen appeared. The first time, reports an expired token, or checks the connection
    /// and reports when it is offline.
    func appeared() async {
        guard !startChecked else {
            return
        }
        startChecked = true
        if phase == .tokenExpired {
            report(.failed(.tokenExpired))
            return
        }
        guard phase == .ready, let refusal = await startRefusal() else {
            return
        }
        // "Join call" may have been tapped meanwhile; it checks for itself.
        if phase == .ready {
            refuse(refusal)
        }
    }

    /// "Join call", and "Try again" after a denied permission: checks the token and the
    /// connection, asks for the camera and the microphone when needed, checks again, and starts
    /// the call. A tap while this runs, or during the call, does nothing.
    func join() async {
        guard phase.canJoin else {
            return
        }
        phase = .askingForPermissions
        if let refusal = await startRefusal() {
            refuse(refusal)
            return
        }
        let camera = await services.requestAccess(.camera)
        let microphone = await services.requestAccess(.microphone)
        if let denied = permissionRefusal(camera: camera, microphone: microphone) {
            refuse(denied)
            return
        }
        if let refusal = await startRefusal() {
            refuse(refusal)
            return
        }
        start()
    }

    /// "Try again" when offline: back to the start when the device is online again.
    func retryConnection() async {
        guard phase == .offline, !checkingConnection else {
            return
        }
        checkingConnection = true
        defer { checkingConnection = false }
        if let refusal = await startRefusal() {
            refuse(refusal)
        } else {
            phase = .ready
        }
    }

    func openSettings() {
        services.openSettings()
    }

    /// An event of the video SDK for call `id`.
    func receive(_ event: RxVideoEvent, call id: Int) {
        guard call?.id == id else {
            return
        }
        switch event {
        case .joined:
            guard !joined else {
                return
            }
            joined = true
            report(.joined)
        case .left, .failed:
            call = nil
            phase = phaseAfter(event)
            report(event)
        }
    }

    /// The view of call `id` left the screen and left the conference with it: the end of the call,
    /// unless the video SDK reported it first.
    func callViewRemoved(call id: Int) {
        guard call?.id == id else {
            return
        }
        call = nil
        phase = .ready
        report(.left)
    }

    /// The handlers of call `id`'s view.
    ///
    /// They hold the model strongly, on purpose. The view's removal is handed over after SwiftUI
    /// has released the screen and its model (the app navigated away during the call), and it must
    /// still reach the app as `.left`, once. Every later call of the handlers, such as a late Jitsi
    /// event, finds the call ended and is ignored. The model holds neither the handlers nor the
    /// view, so nothing keeps it alive once the view and its pending events are gone.
    func handlers(forCall id: Int) -> CallViewHandlers {
        CallViewHandlers(
            onEvent: { event in self.receive(event, call: id) },
            onRemoved: { self.callViewRemoved(call: id) }
        )
    }

    /// Why the call cannot start now: an expired token first, then no connection; `nil` when it can.
    private func startRefusal() async -> PreJoinPhase? {
        if isTokenExpired(payload.token, now: services.now()) {
            return .tokenExpired
        }
        if !(await services.isOnline()) {
            return .offline
        }
        return nil
    }

    private func refuse(_ refusal: PreJoinPhase) {
        phase = refusal
        if let failure = refusal.failure {
            report(.failed(failure))
        }
    }

    private func start() {
        if !services.silenceVideoSDKLog() {
            // The video SDK's lines may reach the device log during this call.
            logger?.log(RxLogEvent(name: "video_log_filter_unavailable", level: .warning))
        }
        callsStarted += 1
        joined = false
        call = ActiveCall(id: callsStarted, conference: conferenceDescription(payload, fallbackSubject: title))
        phase = .inCall
    }

    private func report(_ event: RxVideoEvent) {
        onEvent(event)
    }

    /// Announces the status line of the state the screen entered, when it differs from the last one
    /// announced: a failed try of the same kind says nothing new.
    private func announceStatusLine() {
        guard let status = preJoinStatusLine(phase), status != announcedStatus else {
            return
        }
        announcedStatus = status
        announce(localizedText(status, bundle: bundle))
    }
}
