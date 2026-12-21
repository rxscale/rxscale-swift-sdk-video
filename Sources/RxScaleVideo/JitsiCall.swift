import Foundation
import SwiftUI

#if canImport(JitsiMeetSDK) && canImport(UIKit)
import JitsiMeetSDK
import ObjectiveC
import UIKit

/// Jitsi's options for `conference`, as described; `inspect` sees the builder once the description
/// is applied.
func jitsiOptions(
    _ conference: ConferenceDescription,
    inspect: ((JitsiMeetConferenceOptionsBuilder) -> Void)? = nil
) -> JitsiMeetConferenceOptions {
    JitsiMeetConferenceOptions.fromBuilder { builder in
        builder.serverURL = conference.serverURL
        builder.room = conference.room
        builder.token = conference.token
        builder.setSubject(conference.subject)
        for (key, value) in conference.configOverrides.sorted(by: { $0.key < $1.key }) {
            builder.setConfigOverride(key, withBoolean: value)
        }
        for (flag, value) in conference.featureFlags.sorted(by: { $0.key < $1.key }) {
            builder.setFeatureFlag(flag, withBoolean: value)
        }
        inspect?(builder)
    }
}

/// The call: Jitsi's view inside the SDK's screen, so the call ends with the screen.
///
/// It joins when it is created and leaves the conference when SwiftUI removes it, whether the call
/// ended or the app removed the screen. The call goes on while the app is in the background, with
/// audio, as Jitsi keeps it running.
struct JitsiCallSurface: UIViewRepresentable {
    let conference: ConferenceDescription
    let onEvent: @MainActor (RxVideoEvent) -> Void
    let onRemoved: @MainActor () -> Void

    func makeCoordinator() -> JitsiCallDelegate {
        JitsiCallDelegate(onEvent: onEvent, onRemoved: onRemoved)
    }

    func makeUIView(context: Context) -> JitsiMeetView {
        let view = JitsiMeetView()
        view.delegate = context.coordinator
        context.coordinator.view = view
        JitsiMeet.sharedInstance().instantiateReactNative()
        view.join(jitsiOptions(conference))
        return view
    }

    func updateUIView(_ uiView: JitsiMeetView, context: Context) {}

    static func dismantleUIView(_ uiView: JitsiMeetView, coordinator: JitsiCallDelegate) {
        uiView.delegate = nil
        uiView.leave()
        coordinator.viewRemoved()
    }
}

/// Hands the calls of Jitsi's view delegate to the screen, mapped by `videoEvent`, on the main
/// actor and in the order Jitsi made them. Jitsi finds the methods by their selectors.
///
/// The view's removal is handed over once: from `dismantleUIView`, or, when SwiftUI released the
/// view without dismantling it (for example with the hosting controller that showed it), when
/// this delegate goes away. In that case the view, if it still exists, also leaves the conference.
final class JitsiCallDelegate: NSObject, JitsiMeetViewDelegate {
    private let onEvent: @MainActor (RxVideoEvent) -> Void
    private let onRemoved: @MainActor () -> Void
    private let removalLock = NSLock()
    private var removalHandedOver = false

    /// The call's view, so that it can leave the conference if it was never dismantled.
    weak var view: JitsiMeetView?

    init(onEvent: @escaping @MainActor (RxVideoEvent) -> Void, onRemoved: @escaping @MainActor () -> Void) {
        self.onEvent = onEvent
        self.onRemoved = onRemoved
        super.init()
    }

    @objc(conferenceJoined:)
    func conferenceJoined(_ data: [AnyHashable: Any]!) {
        forward("conferenceJoined", data)
    }

    @objc(conferenceTerminated:)
    func conferenceTerminated(_ data: [AnyHashable: Any]!) {
        forward("conferenceTerminated", data)
    }

    @objc(readyToClose:)
    func ready(toClose data: [AnyHashable: Any]!) {
        forward("readyToClose", data)
    }

    /// The call's view left the screen. Only the first call hands it over.
    func viewRemoved() {
        guard claimRemoval() else {
            return
        }
        let onRemoved = self.onRemoved
        Task { @MainActor in onRemoved() }
    }

    deinit {
        guard claimRemoval() else {
            return
        }
        // SwiftUI did not dismantle the view: it leaves the conference here, and the screen
        // hears of the end.
        let view = self.view
        let onRemoved = self.onRemoved
        Task { @MainActor in
            view?.delegate = nil
            view?.leave()
            onRemoved()
        }
    }

    private func claimRemoval() -> Bool {
        removalLock.lock()
        defer { removalLock.unlock() }
        if removalHandedOver {
            return false
        }
        removalHandedOver = true
        return true
    }

    private func forward(_ name: String, _ data: [AnyHashable: Any]?) {
        guard let event = videoEvent(name: name, data: data) else {
            return
        }
        let onEvent = self.onEvent
        Task { @MainActor in onEvent(event) }
    }
}

/// Jitsi's own copy of its logging library's hub, the class object of `DDLog`; `nil` when Jitsi's
/// image does not export it.
///
/// It is looked up in Jitsi's image, not by name: an app that links the same library has a second
/// class named `DDLog`, and a lookup by name may return that one.
func jitsiLogHub() -> AnyObject? {
    guard
        let image = class_getImageName(JitsiMeetLogger.self),
        let handle = dlopen(image, RTLD_NOLOAD | RTLD_LAZY)
    else {
        return nil
    }
    defer { dlclose(handle) }
    guard let symbol = dlsym(handle, "OBJC_CLASS_$_DDLog") else {
        return nil
    }
    let hub = Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(symbol)).takeUnretainedValue()
    guard
        let metaclass = object_getClass(hub),
        NSStringFromClass(metaclass) == "DDLog",
        let hubImage = class_getImageName(metaclass),
        String(cString: hubImage) == String(cString: image)
    else {
        return nil
    }
    return hub
}

/// Keeps the video SDK's log lines out of the device log.
///
/// Jitsi logs its native, React Native and JavaScript lines through its logging library, and adds
/// a logger that writes them, which can include details of the call, to the unified log in release
/// builds too. This removes the loggers that write to the device from Jitsi's hub. It can be
/// called any number of times, from any thread; `false` when Jitsi's hub cannot be found.
func silenceJitsiLog() -> Bool {
    silenceDeviceLoggers(of: jitsiLogHub())
}
#else
#if os(iOS) && !targetEnvironment(macCatalyst)
#error("RxScaleVideo needs the Jitsi Meet SDK on iOS")
#endif

/// Without the video SDK there are no lines to keep out of the device log.
func silenceJitsiLog() -> Bool {
    true
}

/// The video SDK's error name where it is not part of the build.
let videoSDKUnavailable = "video_sdk_unavailable"

/// Stands in for the call where the video SDK is not part of the build (it runs on iOS only): the
/// call ends at once with `.sdk("video_sdk_unavailable")`.
struct JitsiCallSurface: View {
    let conference: ConferenceDescription
    let onEvent: @MainActor (RxVideoEvent) -> Void
    let onRemoved: @MainActor () -> Void

    var body: some View {
        Color.clear.onAppear {
            onEvent(.failed(.sdk(videoSDKUnavailable)))
        }
    }
}
#endif
