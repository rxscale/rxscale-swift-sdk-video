import Combine
import Foundation
@_spi(RxScaleInternal) import RxScaleCore
#if canImport(UIKit)
import UIKit
#endif

/// What the waiting-room screens of this app know about an entry beyond one screen, by queue uid:
/// the call they handed over to, and whether they reported `.allocated` for it. So a screen made
/// again for the same entry (the app showed it again) shows the same call and does not report
/// `.allocated` a second time. In memory only, and only the last few entries.
final class WaitingRoomCalls: @unchecked Sendable {
    static let shared = WaitingRoomCalls()

    private static let kept = 4

    private struct Record {
        let queueUid: String
        var payload: JoinPayload?
        var allocationReported = false
    }

    private let lock = NSLock()
    private var records: [Record] = []

    func payload(for queueUid: String) -> JoinPayload? {
        lock.lock()
        defer { lock.unlock() }
        return records.first { $0.queueUid == queueUid }?.payload
    }

    func set(_ payload: JoinPayload, for queueUid: String) {
        change(queueUid) { $0.payload = payload }
    }

    /// Forgets the call of `queueUid`, not whether `.allocated` was reported.
    func removePayload(for queueUid: String) {
        change(queueUid) { $0.payload = nil }
    }

    func allocationReported(for queueUid: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return records.first { $0.queueUid == queueUid }?.allocationReported ?? false
    }

    func reportAllocation(for queueUid: String) {
        change(queueUid) { $0.allocationReported = true }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        records.removeAll()
    }

    /// Changes the record of `queueUid`, made when there is none, and keeps it as the newest.
    private func change(_ queueUid: String, _ update: (inout Record) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var record = records.first { $0.queueUid == queueUid } ?? Record(queueUid: queueUid)
        update(&record)
        records.removeAll { $0.queueUid == queueUid }
        records.append(record)
        if records.count > Self.kept {
            records.removeFirst(records.count - Self.kept)
        }
    }
}

/// How loading the call ended.
private enum CallLoad {
    case loaded(JoinPayload)
    case failed(RxError)
    /// A cancellation the screen did not ask for.
    case interrupted
}

/// The tasks of one screen. They are cancelled when the screen's model goes away, also when SwiftUI
/// released the screen without it disappearing first.
private final class ScreenTasks {
    var poll: Task<Void, Never>?
    var connect: Task<Void, Never>?

    deinit {
        poll?.cancel()
        connect?.cancel()
    }
}

/// Has VoiceOver say `text` after what it is saying now: the waiting room's polite announcements.
@MainActor
func announceForVoiceOver(_ text: String) {
    #if canImport(UIKit)
    let announcement = NSAttributedString(string: text, attributes: [.accessibilitySpeechQueueAnnouncement: true])
    UIAccessibility.post(notification: .announcement, argument: announcement)
    #endif
}

/// The state machine of `RxWaitingRoomView`: the status polling while the patient waits, the time
/// away, the hand-over to the video call, leaving the queue and the phone number.
///
/// Each event reaches the app once: `.allocated` once per entry, also when the call cannot be
/// loaded and the screen checks the status again; the ended states once, when the screen enters
/// them.
@MainActor
final class WaitingRoomModel: ObservableObject {
    @Published private(set) var state = WaitingRoomState()
    @Published private(set) var phone: PhoneSection = .hidden
    /// What the patient types into the phone field. It stays in memory, in this model only.
    @Published var phoneInput = ""
    /// The call the screen handed over to; it is shown in `.call`.
    @Published private(set) var payload: JoinPayload?

    let entry: WaitingRoomEntry
    private let client: WaitingRoomClient
    private let videoNow: @MainActor () -> Date
    private let announce: @MainActor (String) -> Void
    private let bundle: Bundle
    private var onEvent: (RxWaitingRoomEvent) -> Void
    private let tasks = ScreenTasks()
    private var visible = false
    /// When the screen left the screen, on the waiting room's clock; `nil` while it is shown.
    private var hiddenSince: Duration?
    private var phoneRequested = false
    private var pollGeneration = 0
    private var connectGeneration = 0

    /// - Parameters:
    ///   - videoNow: the clock of the join token's expiry, the video call's clock.
    ///   - announce: says a text to VoiceOver.
    ///   - bundle: the texts of the screen and of the announcements.
    init(
        entry: WaitingRoomEntry,
        client: WaitingRoomClient,
        videoNow: @escaping @MainActor () -> Date = { Date() },
        announce: @escaping @MainActor (String) -> Void = announceForVoiceOver,
        bundle: Bundle = videoBundle,
        onEvent: @escaping (RxWaitingRoomEvent) -> Void
    ) {
        self.entry = entry
        self.client = client
        self.videoNow = videoNow
        self.announce = announce
        self.bundle = bundle
        self.onEvent = onEvent
        // A screen made again for the entry does not report `.allocated` a second time.
        self.state.allocationReported = WaitingRoomCalls.shared.allocationReported(for: entry.queueUid)
    }

    /// The call to show instead of the waiting room, in `.call`.
    var call: JoinPayload? {
        state.phase == .call ? payload : nil
    }

    /// What the screen shows, in the language of `bundle`.
    func content(in bundle: Bundle) -> WaitingRoomContent {
        waitingRoomContent(state: state, visitReason: entry.visitReason, phone: phone, phoneInput: phoneInput, bundle: bundle)
    }

    /// What the screen shows, in the language of the model's bundle.
    var screen: WaitingRoomContent {
        content(in: bundle)
    }

    /// Hands the next events to `handler`: the app's latest closure.
    func setEventHandler(_ handler: @escaping (RxWaitingRoomEvent) -> Void) {
        onEvent = handler
    }

    /// The screen appeared: it reads the status, and the phone number the first time. Back after
    /// more than two minutes off the screen, it drops the position it showed and checks again.
    func appeared() {
        visible = true
        if !phoneRequested && state.phase.polls {
            phoneRequested = true
            readPhone()
        }
        if let since = hiddenSince {
            hiddenSince = nil
            update(state.shownAgain(after: client.clock.now() - since))
        } else {
            sync()
        }
    }

    /// The screen left the screen: no more status reads until it appears again.
    func disappeared() {
        visible = false
        hiddenSince = client.clock.now()
        sync()
    }

    func perform(_ action: WaitingRoomAction) {
        switch action {
        case .savePhone:
            savePhone()
        case .leave:
            leave()
        case .retry:
            if state.phase == .connectFailed {
                update(state.retryConnect())
            }
        case .rejoin:
            if state.phase.ended {
                onEvent(.rejoinRequested)
            }
        }
    }

    /// An event of the video call the screen handed over to.
    func videoEvent(_ event: RxVideoEvent) {
        onEvent(.video(event))
        if case .failed(.tokenExpired) = event, state.phase == .call {
            // The link expired on the pre-join screen. The waiting room has no appointment to open
            // again: it loads a new link while the entry is still allocated.
            WaitingRoomCalls.shared.removePayload(for: entry.queueUid)
            payload = nil
            update(state.retryConnect())
        }
    }

    /// Moves to `next`: reports the event of the phase it enters, once, announces what changed,
    /// and starts or stops the polling and the loading of the call.
    private func update(_ next: WaitingRoomState) {
        let before = state
        state = next
        if next.phase != before.phase {
            switch next.phase {
            case .connecting:
                // Allocated only for the entry's first allocation, also when the screen comes back
                // to checking from a call that could not be loaded.
                if before.phase.polls && !before.allocationReported {
                    WaitingRoomCalls.shared.reportAllocation(for: entry.queueUid)
                    onEvent(.allocated)
                }
            case .timedOut:
                onEvent(.timedOut)
            case .cancelled:
                onEvent(.cancelled)
            case .left:
                onEvent(.left)
            case .checking, .waiting, .connectFailed, .call, .unavailable:
                break
            }
        }
        if let announcement = waitingAnnouncement(from: before, to: next) {
            announce(announcementText(announcement, bundle: bundle))
        }
        sync()
    }

    /// Starts what the state needs while the screen is visible, and stops what it no longer needs.
    private func sync() {
        let polls = visible && state.phase.polls
        if polls && tasks.poll == nil && !state.leaving {
            startPolling()
        } else if !polls, let task = tasks.poll {
            task.cancel()
            tasks.poll = nil
            pollGeneration += 1
        }
        let connects = visible && state.phase == .connecting
        if connects && tasks.connect == nil {
            startConnecting()
        } else if !connects, let task = tasks.connect {
            task.cancel()
            tasks.connect = nil
            connectGeneration += 1
        }
    }

    private func startPolling() {
        pollGeneration += 1
        let generation = pollGeneration
        let events = client.pollEvents(entry, readAtOnce: !state.readLater)
        tasks.poll = Task { [weak self] in
            do {
                for try await event in events {
                    guard let model = self, model.pollGeneration == generation else {
                        return
                    }
                    model.receive(event)
                }
                self?.pollEnded(generation: generation, failure: nil)
            } catch let error as RxError {
                self?.pollEnded(generation: generation, failure: error)
            } catch {
                // A cancellation: the screen's own (the generation moved on), or one the HTTP stack
                // reported by itself.
                self?.pollInterrupted(generation: generation)
            }
        }
    }

    private func receive(_ event: PollEvent) {
        switch event {
        case .foreground(let inForeground, let time):
            // The time the app changed, which can be long before the screen hears of it.
            update(inForeground ? state.foregrounded(at: time) : state.backgrounded(at: time))
        case .status(let status):
            update(state.received(status))
        case .failed:
            update(state.readFailed())
        }
    }

    /// The polling ended: after a final status, or with an error no later read can pass.
    private func pollEnded(generation: Int, failure: RxError?) {
        guard generation == pollGeneration else {
            return
        }
        tasks.poll = nil
        guard let error = failure else {
            // A final status the screen did not take, because the patient is leaving: the leave
            // decides; after its failure the polling starts again.
            sync()
            return
        }
        if state.phase.polls {
            update(state.unavailable())
            onEvent(.failed(error))
        }
    }

    /// The polling stopped by a cancellation the screen did not ask for: it reads again after the
    /// interval, instead of waiting without reads.
    private func pollInterrupted(generation: Int) {
        guard generation == pollGeneration else {
            return
        }
        tasks.poll = nil
        update(state.readInterrupted())
    }

    private func startConnecting() {
        connectGeneration += 1
        let generation = connectGeneration
        let entry = self.entry
        let client = self.client
        // A call in memory whose link has expired is not shown: a new link is loaded instead.
        let now = videoNow()
        let kept = WaitingRoomCalls.shared.payload(for: entry.queueUid).flatMap { payload in
            isTokenExpired(payload.token, now: now) ? nil : payload
        }
        tasks.connect = Task { [weak self] in
            let load: CallLoad
            if let kept = kept {
                load = .loaded(kept)
            } else {
                do {
                    load = .loaded(try await client.joinPayload(entry))
                } catch let error as RxError {
                    load = .failed(error)
                } catch {
                    // A cancellation: the screen's own (the generation moved on), or one the HTTP
                    // stack reported by itself.
                    load = .interrupted
                }
            }
            self?.connectEnded(generation: generation, load: load)
        }
    }

    private func connectEnded(generation: Int, load: CallLoad) {
        guard generation == connectGeneration, state.phase == .connecting else {
            return
        }
        tasks.connect = nil
        switch load {
        case .failed(let error):
            switch error {
            case .notFound:
                // The entry or its credential is unknown: no new attempt can load the call.
                update(state.unavailable())
                onEvent(.failed(error))
            case .network, .timeout:
                update(state.connectFailed(.network))
            case .validation:
                // 400: the entry is not allocated (any more), e.g. cancelled after the doctor took
                // the patient. Trying again cannot help: back to checking, where the next status
                // read, after the polling interval, decides.
                update(state.recheck())
            case .rateLimited, .conflict, .paymentRequired, .server, .unauthorized, .featureUnavailable, .tokenProvider:
                update(state.connectFailed(.other))
            }
        case .interrupted:
            // Not the screen's own cancellation: the patient can try again.
            update(state.connectFailed(.other))
        case .loaded(let loaded):
            if isTokenExpired(loaded.token, now: videoNow()) {
                WaitingRoomCalls.shared.removePayload(for: entry.queueUid)
                update(state.connectFailed(.expired))
                return
            }
            WaitingRoomCalls.shared.set(loaded, for: entry.queueUid)
            payload = loaded
            update(state.connected())
        }
    }

    private func readPhone() {
        let client = self.client
        let entry = self.entry
        Task { [weak self] in
            let section = await phoneSection(client: client, entry: entry)
            self?.phone = section
        }
    }

    private func savePhone() {
        let number = phoneInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !number.isEmpty, case .missing(let saving, _) = phone, !saving else {
            return
        }
        phone = .missing(saving: true, error: nil)
        let client = self.client
        let entry = self.entry
        Task { [weak self] in
            let next: PhoneSection
            do {
                try await client.setPhone(entry, phoneNumber: number)
                self?.phoneInput = ""
                next = await phoneSection(client: client, entry: entry)
            } catch let error as RxError {
                switch error {
                case .conflict:
                    // A number is on file, possibly this one from an attempt whose answer was lost.
                    self?.phoneInput = ""
                    next = await phoneSection(client: client, entry: entry)
                case .validation:
                    next = .missing(saving: false, error: .invalid)
                default:
                    next = .missing(saving: false, error: .failed)
                }
            } catch {
                next = .missing(saving: false, error: .failed)
            }
            self?.phone = next
        }
    }

    private func leave() {
        guard state.phase.polls, !state.leaving else {
            return
        }
        update(state.leaveStarted())
        let client = self.client
        let entry = self.entry
        Task { [weak self] in
            let left: Bool
            do {
                try await client.leave(entry)
                left = true
            } catch {
                left = false
            }
            guard let model = self else {
                return
            }
            model.update(left ? model.state.leaveSucceeded() : model.state.leaveFailedNow())
        }
    }
}

/// The phone section for `entry`'s number on file; hidden when it cannot be read.
private func phoneSection(client: WaitingRoomClient, entry: WaitingRoomEntry) async -> PhoneSection {
    let phone: WaitingRoomPhone
    do {
        phone = try await client.phone(entry)
    } catch {
        return .hidden
    }
    if !phone.hasPhone {
        return .missing(saving: false, error: nil)
    }
    if let masked = phone.maskedNumber {
        return .onFile(masked)
    }
    return .hidden
}
