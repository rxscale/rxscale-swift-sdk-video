#if os(iOS) && !targetEnvironment(macCatalyst) && !canImport(JitsiMeetSDK)
#error("the adapter tests need the Jitsi Meet SDK on iOS")
#endif

#if canImport(JitsiMeetSDK) && canImport(UIKit)
import Foundation
import JitsiMeetSDK
import XCTest
@testable import RxScaleVideo

/// The adapter against the real video SDK, which exists on iOS only.
final class JitsiAdapterTests: XCTestCase {
    func testJitsisOptionsCarryTheDescription() {
        let payload = joinPayload()
        let conference = conferenceDescription(payload, fallbackSubject: testFallbackTitle)
        var config: [AnyHashable: Any] = [:]

        let options = jitsiOptions(conference) { builder in config = builder.config }

        XCTAssertEqual(options.serverURL?.absoluteString, "https://meet.example.com")
        XCTAssertEqual(options.room, "room-0001")
        XCTAssertEqual(options.token, payload.token)
        XCTAssertEqual(config["subject"] as? String, "Example Health consultation")
        XCTAssertEqual(config["readOnlyName"] as? Bool, true)
        XCTAssertEqual(config.count, 2)
        let flags = options.featureFlags as? [String: Bool]
        XCTAssertEqual(flags, Dictionary(uniqueKeysWithValues: disabledFeatureFlags.map { ($0, false) }))
    }

    /// The video SDK finds the delegate's methods by their selectors.
    func testTheDelegateAnswersTheSelectorsTheVideoSDKCalls() {
        let delegate = JitsiCallDelegate(onEvent: { _ in }, onRemoved: {})

        for selector in ["conferenceJoined:", "conferenceTerminated:", "readyToClose:"] {
            XCTAssertTrue(delegate.responds(to: NSSelectorFromString(selector)), selector)
        }
        XCTAssertFalse(
            delegate.responds(to: NSSelectorFromString("enterPictureInPicture:")),
            "without it the video SDK shows no picture-in-picture button"
        )
        XCTAssertFalse(delegate.responds(to: NSSelectorFromString("conferenceWillJoin:")), "not reported")
    }

    func testTheDelegateForwardsTheCallsEventsInOrder() {
        let received = expectation(description: "three events")
        received.expectedFulfillmentCount = 3
        let events = EventList()
        let delegate = JitsiCallDelegate(
            onEvent: { event in
                events.events.append(event)
                received.fulfill()
            },
            onRemoved: {}
        )

        delegate.conferenceJoined(["url": "\(testServer)/\(testRoom)"])
        delegate.conferenceTerminated(["error": "connection.passwordRequired"])
        delegate.ready(toClose: [:])
        wait(for: [received], timeout: 5)

        XCTAssertEqual(events.events, [.joined, .failed(.tokenExpired), .left])
    }

    /// Jitsi's delegate calls after the app removed the screen, through the real delegate and its
    /// hops to the main actor: the end reaches the app once and nothing crashes.
    @MainActor
    func testLateDelegateCallsAfterTheScreenIsGoneAreHandledOnce() async {
        let events = EventList()
        let device = FakeDevice()
        device.grantAll()
        var model: VideoCallModel? = VideoCallModel(
            payload: joinPayload(),
            fallbackTitle: testFallbackTitle,
            services: device.services,
            logger: nil,
            onEvent: { events.events.append($0) }
        )
        await model?.join()
        guard let call = model?.call?.id, let handlers = model?.handlers(forCall: call) else {
            return XCTFail("the call did not start")
        }
        let delegate = JitsiCallDelegate(onEvent: handlers.onEvent, onRemoved: handlers.onRemoved)
        model = nil

        delegate.conferenceJoined(["url": "\(testServer)/\(testRoom)"])
        delegate.viewRemoved()
        delegate.conferenceTerminated(["error": "connection.droppedError"])
        delegate.ready(toClose: [:])
        await drainMainActor()

        XCTAssertEqual(events.events, [.joined, .left])
    }

    /// Loggers that may stay in Jitsi's hub after silencing: none. Only an app could add one, a
    /// handler of its own through the video SDK's logger, and nothing in this process does. A
    /// logger the SDK does not know, such as a device logger renamed in a new Jitsi version, fails
    /// the test below.
    private let loggersAllowedToStay: Set<String> = []

    /// The removal is process-wide and cannot be undone, so this test does not rely on running
    /// first: it pins the end state, in which Jitsi's hub keeps no logger that is not explicitly
    /// allowed, and that silencing again is harmless. That Jitsi adds a device logger at all shows
    /// in its binary's start-up code, and was seen on the Simulator with the first version of this
    /// test.
    func testTheVideoSDKsDeviceLoggersAreRemoved() throws {
        let hub = try XCTUnwrap(jitsiLogHub(), "the video SDK's own log hub")

        XCTAssertTrue(silenceJitsiLog())
        XCTAssertTrue(silenceJitsiLog(), "silencing again is harmless")

        let after = try XCTUnwrap(loggerClassNames(of: hub))
        XCTAssertEqual(after.filter { !loggersAllowedToStay.contains($0) }, [], "loggers left in the video SDK's hub")
    }

    /// An app that links the same logging library has a second class named `DDLog`; this test
    /// target defines one. The SDK finds Jitsi's own hub in Jitsi's image, whichever class the name
    /// lookup returns.
    ///
    /// The test cannot force the runtime to return the app's class by name: which of two classes
    /// with one name a lookup returns is up to the runtime, and the test bundle loads after Jitsi.
    /// It records which image `NSClassFromString("DDLog")` returned, so a run shows whether the
    /// collision case was exercised; the lookup itself does not depend on the name.
    func testFindsTheVideoSDKsOwnHubBesideAnAppsLoggingLibrary() throws {
        let jitsiImage = String(cString: try XCTUnwrap(class_getImageName(JitsiMeetLogger.self)))
        let appImage = String(cString: try XCTUnwrap(class_getImageName(AppLoggingLibraryHub.self)))
        XCTAssertNotEqual(appImage, jitsiImage, "the second DDLog is outside the video SDK")
        let byName = try XCTUnwrap(NSClassFromString("DDLog"))
        let byNameImage = String(cString: try XCTUnwrap(class_getImageName(byName)))
        let returned = byNameImage == jitsiImage ? "the video SDK's" : (byNameImage == appImage ? "the app's" : "another")
        print("NSClassFromString(\"DDLog\") returned \(returned) class, in \(byNameImage)")

        let hub = try XCTUnwrap(jitsiLogHub())
        let metaclass = try XCTUnwrap(object_getClass(hub))
        XCTAssertEqual(NSStringFromClass(metaclass), "DDLog")
        XCTAssertEqual(String(cString: try XCTUnwrap(class_getImageName(metaclass))), jitsiImage)
        XCTAssertNotNil(loggerClassNames(of: hub), "it is the library's hub, with its methods")
    }

    /// SwiftUI released the call's view without dismantling it: the delegate's end hands the
    /// removal over, so the screen still hears of the end.
    @MainActor
    func testADelegateThatGoesAwayHandsTheRemovalOver() async {
        let removals = Counter()
        var delegate: JitsiCallDelegate? = JitsiCallDelegate(onEvent: { _ in }, onRemoved: { removals.count += 1 })
        XCTAssertNotNil(delegate)
        delegate = nil

        await drainMainActor()
        XCTAssertEqual(removals.count, 1)
    }

    /// After `dismantleUIView` handed the removal over, the delegate's end adds nothing; a second
    /// removal would be ignored by the screen as well (`VideoCallModelTests`).
    @MainActor
    func testTheRemovalIsHandedOverOnce() async {
        let removals = Counter()
        var delegate: JitsiCallDelegate? = JitsiCallDelegate(onEvent: { _ in }, onRemoved: { removals.count += 1 })
        delegate?.viewRemoved()
        delegate?.viewRemoved()
        delegate = nil

        await drainMainActor()
        XCTAssertEqual(removals.count, 1)
    }

    /// The same through the screen: a call whose view went away without being dismantled ends
    /// with `.left`, once.
    @MainActor
    func testACallWhoseViewWasNeverDismantledEndsWithLeft() async {
        let events = EventList()
        let device = FakeDevice()
        device.grantAll()
        let model = VideoCallModel(
            payload: joinPayload(),
            fallbackTitle: testFallbackTitle,
            services: device.services,
            logger: nil,
            onEvent: { events.events.append($0) }
        )
        await model.join()
        guard let call = model.call?.id else {
            return XCTFail("the call did not start")
        }
        let handlers = model.handlers(forCall: call)
        var delegate: JitsiCallDelegate? = JitsiCallDelegate(onEvent: handlers.onEvent, onRemoved: handlers.onRemoved)
        delegate?.conferenceJoined(["url": "\(testServer)/\(testRoom)"])
        XCTAssertNotNil(delegate)
        delegate = nil

        await drainMainActor()
        XCTAssertEqual(events.events, [.joined, .left])
        XCTAssertEqual(model.phase, .ready)
    }

    /// Main-actor work runs in order: once this marker ran, every hop queued before it has run.
    @MainActor
    private func drainMainActor() async {
        let drained = Flag()
        Task { @MainActor in drained.isSet = true }
        await waitUntil("the queued main-actor work ran") { drained.isSet }
    }
}

private final class Flag {
    var isSet = false
}

private final class Counter {
    var count = 0
}

/// A second class named `DDLog`, as in an app that links CocoaLumberjack itself.
@objc(DDLog)
private final class AppLoggingLibraryHub: NSObject {}
#endif
