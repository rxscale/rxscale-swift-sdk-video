import Foundation
@_spi(RxScaleInternal) import RxScaleCore

extension RxScale {
    /// The waiting-room client of this `RxScale`: one instance per `RxScale`.
    public var waitingRoom: WaitingRoomClient {
        client(WaitingRoomClient.self) { rx in
            WaitingRoomClient(http: rx.http, joinPayloads: rx.joinPayloads, foreground: .shared)
        }
    }
}

/// The on-demand waiting room: the patient queues, and the next free doctor takes them into a video
/// call. Every call throws an `RxError` when it fails, and `CancellationError` when the calling task
/// is cancelled.
///
/// An entry's queue uid is its credential: the calls that take a `WaitingRoomEntry` send it as
/// `Authorization: Queue <queue uid>`. A queue uid that cannot be sent in a URL path or in a header
/// names no entry: those calls fail with `RxError.notFound` without a request.
public final class WaitingRoomClient: Sendable {
    private static let base = "/v1/patient/waiting-room"

    /// How often the status is read while the app is in the foreground. Each read is also the
    /// entry's heartbeat.
    static let pollInterval: Duration = .seconds(15)

    private let http: RxHttpClient
    private let joinPayloads: RxJoinPayloads
    private let interval: Duration

    /// Whether the app is in the foreground; the polling reads nothing in the background.
    let foreground: AppForeground

    /// The clock of the polling and of the screen's time away: the one `foreground` stamps its
    /// changes on, which goes on while the device sleeps (`WaitingRoomClock.continuous` for the
    /// app's own `AppForeground.shared`).
    var clock: WaitingRoomClock {
        foreground.clock
    }

    init(
        http: RxHttpClient,
        joinPayloads: RxJoinPayloads,
        foreground: AppForeground,
        pollInterval: Duration = WaitingRoomClient.pollInterval
    ) {
        self.http = http
        self.joinPayloads = joinPayloads
        self.foreground = foreground
        self.interval = pollInterval
    }

    /// Puts the patient into the waiting room of `shopUid`. Your backend knows `patientProfileUid`
    /// from the Management API. The shop must allow patients to register themselves; otherwise, and
    /// for a patient or preferred doctor the shop does not know, this fails with `RxError.notFound`.
    ///
    /// Each call adds an entry, so a failed call is not repeated by the SDK. When its answer was
    /// lost (`RxError.network`, `RxError.timeout`), an entry may have been made all the same.
    public func register(
        shopUid: String,
        patientProfileUid: String,
        preferredDoctorUid: String? = nil,
        visitReason: String? = nil
    ) async throws -> WaitingRoomEntry {
        let body = try jsonBody(RegisterBody(
            shopUid: shopUid,
            patientProfileUid: patientProfileUid,
            preferredDoctorUid: preferredDoctorUid,
            visitReason: visitReason
        ))
        let response = try await http.send(RxRequest(method: "POST", path: Self.base + "/register", body: body))
        let registered = try response.decode(RegisteredWire.self)
        return WaitingRoomEntry(queueUid: registered.queueUid, visitReason: visitReason)
    }

    /// Where `entry` stands now. Each call is also the entry's heartbeat: the server stops offering
    /// an entry to doctors 120 s after its last status call. `updates(_:)` calls it for you.
    public func status(_ entry: WaitingRoomEntry) async throws -> WaitingRoomStatus {
        let response = try await http.send(try queueRequest("GET", "/{queue_uid}/status", entry))
        // A state the SDK does not know cannot be shown: the answer is unusable, as if undecodable.
        guard let status = try response.decode(StatusWire.self).model() else {
            throw RxError.server(status: response.status)
        }
        return status
    }

    /// The status of `entry`, read at once and then every 15 seconds while the app is in the
    /// foreground, which keeps the patient visible to doctors. About two minutes after the last
    /// read, doctors no longer see the patient in the waiting room; the entry keeps its place in the
    /// queue, and the next read brings the patient back. Nothing is read while the app is in the
    /// background; back in the foreground the status is read at once (15 seconds after the last
    /// read at the earliest, counted on a clock that goes on while the device sleeps).
    ///
    /// Reading starts when you start iterating the stream, not when you call `updates(_:)`. A
    /// reader that falls behind gets the newest status, not a backlog. The stream finishes after
    /// `.allocated`, `.timedOut` or `.cancelled`. A read that fails with `RxError.network`,
    /// `.timeout`, `.rateLimited` or `.server` is skipped, and so is the API's fixed
    /// `400 {"error": "Bad request"}`, which it answers for some failures of its own (`.validation`
    /// with that message and no fields). The next read follows 15 seconds later, and the entry
    /// keeps its place. Any other error finishes the stream by throwing that error. Ending the
    /// iteration (breaking out of the loop, or dropping the iterator), or cancelling its task, stops
    /// the reads, also while the app keeps the sequence. Each iteration starts over.
    public func updates(_ entry: WaitingRoomEntry) -> WaitingRoomUpdates {
        WaitingRoomUpdates { [self] in
            pollStream(entry, readAtOnce: true, bufferingPolicy: .bufferingNewest(1)) { (event: PollEvent) -> WaitingRoomStatus? in
                if case .status(let status) = event {
                    return status
                }
                return nil
            }
        }
    }

    /// `updates(_:)` with the foreground changes and the skipped failures, for the waiting-room
    /// screen, which reads every event; the first read follows after the interval unless
    /// `readAtOnce`. Reading starts at once.
    func pollEvents(_ entry: WaitingRoomEntry, readAtOnce: Bool = true) -> AsyncThrowingStream<PollEvent, Error> {
        pollStream(entry, readAtOnce: readAtOnce, bufferingPolicy: .unbounded) { (event: PollEvent) -> PollEvent? in
            event
        }
    }

    /// The polling of `entry` as a stream of the events `pick` keeps; ending the stream stops it.
    private func pollStream<Element: Sendable>(
        _ entry: WaitingRoomEntry,
        readAtOnce: Bool,
        bufferingPolicy: AsyncThrowingStream<Element, Error>.Continuation.BufferingPolicy,
        pick: @escaping @Sendable (PollEvent) -> Element?
    ) -> AsyncThrowingStream<Element, Error> {
        AsyncThrowingStream(bufferingPolicy: bufferingPolicy) { continuation in
            let task = Task {
                do {
                    await self.foreground.start()
                    try await pollStatus(
                        foreground: self.foreground,
                        interval: self.interval,
                        readAtOnce: readAtOnce,
                        emit: { event in
                            if let element = pick(event) {
                                _ = continuation.yield(element)
                            }
                        },
                        fetch: { try await self.status(entry) }
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// What the video call needs, once `entry` is `.allocated`: the room, the patient's token, its
    /// expiry (read from the token's `exp`), the video server and the room's title, resolved as for
    /// a scheduled join. Before a doctor took the patient this fails with `RxError.validation`.
    public func joinPayload(_ entry: WaitingRoomEntry) async throws -> JoinPayload {
        let response = try await http.send(try queueRequest("GET", "/{queue_uid}/video-token", entry))
        let video = try response.decode(VideoTokenWire.self)
        // The answer has no expires_at; a token without a readable exp, or without a video host,
        // cannot be used: the answer is unusable, as if undecodable.
        guard let expiresAt = jwtExpiresAt(video.token) else {
            throw RxError.server(status: response.status)
        }
        guard let payload = try await joinPayloads.resolve(roomName: video.videoRoomId, token: video.token, expiresAt: expiresAt) else {
            throw RxError.server(status: response.status)
        }
        return payload
    }

    /// Takes `entry` out of the queue. Its status is `.cancelled` afterwards.
    public func leave(_ entry: WaitingRoomEntry) async throws {
        _ = try await http.send(try queueRequest("DELETE", "/{queue_uid}", entry))
    }

    /// Whether the patient of `entry` has a phone number on file, and its masked form.
    public func phone(_ entry: WaitingRoomEntry) async throws -> WaitingRoomPhone {
        try await http.send(try queueRequest("GET", "/{queue_uid}/phone", entry)).decode(PhoneWire.self).model()
    }

    /// Sets `phoneNumber` (5 to 20 characters) as the number of the patient of `entry`, so the practice can
    /// reach them. It only fills in a missing number: when one is on file this fails with
    /// `RxError.conflict` and the number on file stays. A number the API refuses is
    /// `RxError.validation` on the field `phone_number`.
    ///
    /// The request is repeated after a network failure or a `502`, `503` or `504`. When the API took
    /// the first attempt but its answer was lost, the repeat fails with `RxError.conflict`: read
    /// `phone(_:)` to see the number on file.
    public func setPhone(_ entry: WaitingRoomEntry, phoneNumber: String) async throws {
        let body = try jsonBody(PhoneBody(phoneNumber: phoneNumber))
        _ = try await http.send(try queueRequest("PUT", "/{queue_uid}/phone", entry, body: body))
    }

    /// The doctors online for `shopUid` now, so the app can offer the waiting room only when someone
    /// can take the patient.
    public func onlineDoctors(shopUid: String) async throws -> [OnlineDoctor] {
        let request = RxRequest(method: "GET", path: Self.base + "/online-doctors", query: ["shop_uid": shopUid])
        return try await http.send(request).decode(OnlineDoctorsWire.self).doctors.map { $0.model() }
    }

    /// A request for `entry`'s route `route`: the queue uid goes in as the path's `{queue_uid}` and
    /// as the credential. One that cannot be sent there names no entry: `notFound`, as the server
    /// would say.
    private func queueRequest(
        _ method: String,
        _ route: String,
        _ entry: WaitingRoomEntry,
        body: RxRequestBody? = nil
    ) throws -> RxRequest {
        let queueUid = entry.queueUid
        guard isPathSegment(queueUid), isVisibleASCII(queueUid) else {
            throw RxError.notFound
        }
        return RxRequest(
            method: method,
            path: Self.base + route,
            pathArguments: ["queue_uid": queueUid],
            headers: ["Authorization": "Queue " + queueUid],
            body: body
        )
    }
}

/// Whether `text` has only visible ASCII characters (`!` to `~`): no space, no control character,
/// no line break, nothing outside ASCII.
private func isVisibleASCII(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy { (0x21...0x7E).contains($0.value) }
}

private func jsonBody<Body: Encodable>(_ body: Body) throws -> RxRequestBody {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    return RxRequestBody(data: try encoder.encode(body), contentType: "application/json")
}

/// The statuses of a waiting-room entry, from `WaitingRoomClient.updates(_:)`. Each iterator reads
/// on its own, from its first `next()` until it ends or is dropped: the reads belong to the
/// iterator, not to the sequence, so a loop the app breaks out of stops them although the app
/// still holds the sequence.
public struct WaitingRoomUpdates: AsyncSequence, Sendable {
    public typealias Element = WaitingRoomStatus

    private let make: @Sendable () -> AsyncThrowingStream<WaitingRoomStatus, Error>

    init(_ make: @escaping @Sendable () -> AsyncThrowingStream<WaitingRoomStatus, Error>) {
        self.make = make
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(OnFirstRead(make))
    }

    public struct Iterator: AsyncIteratorProtocol {
        // The one reference to the reads: dropping the iterator drops them, which stops the polling.
        private let reads: OnFirstRead<WaitingRoomStatus>

        fileprivate init(_ reads: OnFirstRead<WaitingRoomStatus>) {
            self.reads = reads
        }

        public mutating func next() async throws -> WaitingRoomStatus? {
            try await reads.next()
        }
    }
}

/// A stream made on the first `next()`, so that its reading starts only then, as a cold stream's
/// does. It holds the stream's only iterator: when it goes, the stream ends and its producer stops.
/// One reader at a time, as an iterator is read.
private final class OnFirstRead<Element: Sendable>: @unchecked Sendable {
    private let make: @Sendable () -> AsyncThrowingStream<Element, Error>
    private var iterator: AsyncThrowingStream<Element, Error>.Iterator?

    init(_ make: @escaping @Sendable () -> AsyncThrowingStream<Element, Error>) {
        self.make = make
    }

    func next() async throws -> Element? {
        let current: AsyncThrowingStream<Element, Error>.Iterator
        if let existing = iterator {
            current = existing
        } else {
            current = make().makeAsyncIterator()
            iterator = current
        }
        // The iterator is a reference to the stream's state: a copy reads the same stream.
        var reading = current
        return try await reading.next()
    }
}
