# RxScale Patient Video SDK for iOS

The video call of the RxScale Patient SDK for iOS, as a SwiftUI view: a pre-join screen in your
app's theme, then the call. It also holds the waiting room, the way into a video consultation
without an appointment. It builds on the core package,
[rxscale-swift-sdk](https://github.com/rxscale/rxscale-swift-sdk), which holds `RxScale`, the
theme and `scheduling.join`. As there, create one `RxScale` per signed-in patient and drop it when
the patient signs out: the tokens and sessions it fetched for that patient live in the instance.

| Library | What it contains |
|---|---|
| `RxScaleVideo` | `RxVideoCallView`, `RxVideoEvent` and `RxVideoFailure`; the waiting room: `rxScale.waitingRoom` (`WaitingRoomClient`), `RxWaitingRoomView` and `RxWaitingRoomEvent`. |

## Requirements

- iOS 16 or later. The package builds for iOS only.
- Xcode 16 or later (Swift 6.0 or later). The package is built in the Swift 5 language mode.

## Installation

Add both packages with Swift Package Manager, with the same version. In Xcode choose **File > Add
Package Dependencies…** and add `https://github.com/rxscale/rxscale-swift-sdk` and
`https://github.com/rxscale/rxscale-swift-sdk-video`. In a `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/rxscale/rxscale-swift-sdk", .upToNextMinor(from: "0.1.0")),
    .package(url: "https://github.com/rxscale/rxscale-swift-sdk-video", .upToNextMinor(from: "0.1.0")),
],
targets: [
    .target(
        name: "MyApp",
        dependencies: [
            .product(name: "RxScaleCore", package: "rxscale-swift-sdk"),
            .product(name: "RxScaleScheduling", package: "rxscale-swift-sdk"),
            .product(name: "RxScaleVideo", package: "rxscale-swift-sdk-video"),
        ]
    ),
]
```

Each version of this package requires exactly the same version of `rxscale-swift-sdk`: the two
are released together, with one version. Before 1.0, a minor version can change the API, so
`.upToNextMinor` is the safe range.

`RxScaleVideo` is built on the Jitsi Meet SDK, at exactly version 13.3.3 (its Lite build, without
third-party SDKs). That exact version applies to your whole app. An app that already uses another
version of the Jitsi Meet SDK cannot add this package.

## Video call

`RxVideoCallView` shows the call for a `JoinPayload` from `rxScale.scheduling.join`. Import
`RxScaleVideo` next to `RxScaleCore`. It starts with a pre-join screen in your `RxTheme`'s colours,
with your logo. When the patient taps "Join call", the screen asks for the camera and the
microphone, and then shows the call.

```swift
import RxScaleCore
import RxScaleVideo

RxVideoCallView(rx: rxScale, payload: payload) { event in
    switch event {
    case .joined:
        break
    case .left:
        closeCallScreen()
    case .failed(.tokenExpired):
        joinAgain() // a new payload from scheduling.join
    case .failed(.offline):
        break // the screen shows the offline state with "Try again"
    case .failed(.cameraDenied), .failed(.microphoneDenied):
        break // the screen links to Settings
    case .failed(.sdk):
        showGenericError()
    }
}
```

- The screen refuses to start, and reports `.failed`, when the payload's token has less than 30
  seconds left by its `exp`, when the device is offline, or when the patient does not allow the
  camera or the microphone. A denied permission shows a link to your app's page in Settings.
- The SDK checks the token's expiry before starting; a call the server ends straight away reports `left`.
- `.sdk(message)` carries the video SDK's error name. When a call ends, the screen shows the
  pre-join screen again, or the expired or offline state.
- The call runs inside the view. When your app removes the view during the call, for example by
  navigating back, the SDK leaves the call and reports `.left`. Each event reaches `onEvent` once.
- Show `RxVideoCallView` where your app can remove it, behind a back button or a close control. If
  the video SDK stops responding during a call, that is the patient's only way out.
- When your app goes to the background, the call goes on with audio.
- The screen's texts are in English and German: German when your app runs in German, English
  otherwise.
- For VoiceOver, the title is a heading, and each change of state is announced once, after what
  VoiceOver is saying: what went wrong when the start was refused, else the message.
- For UI automation, the screen's accessibility identifiers are stable: the screen is
  `rx_video_state_<state>` (`ready`, `camera_denied`, `microphone_denied`,
  `camera_and_microphone_denied`, `expired`, `offline`, `in_call`), its elements `rx_video_logo`,
  `rx_video_title`, `rx_video_status`, `rx_video_message`, `rx_video_join`,
  `rx_video_open_settings`, `rx_video_try_again` and `rx_video_retry_connection`. On the pre-join
  screen, an identifier your app sets on `RxVideoCallView` names the view itself and leaves these in
  place.
- The SDK keeps the video SDK's own log lines out of the device log, because they can contain the
  patient's name and the consultation title. A log handler your app adds to the video SDK itself
  still receives them. If the SDK cannot keep them out, it logs `video_log_filter_unavailable` to
  your `RxLogger`, and the call starts anyway.

### Good to know

- The video SDK reports every call to iOS as a phone call (CallKit). So each consultation appears
  in the iPhone's call history (Recents in the Phone app, which iCloud can sync to the patient's
  other devices), with the consultation title and the call's web address, which contains the
  room's name. During the call, the title also shows on the lock screen and in the system's call
  screen.
- The SDK has no setting that turns this off. Mention it in your app's privacy information.

### What your app needs for video

- `NSCameraUsageDescription` and `NSMicrophoneUsageDescription` in your `Info.plist`. Without
  them iOS ends your app when the screen asks for access.
- The background modes Audio and Voice over IP (`UIBackgroundModes` with `audio` and `voip`), so
  that the call goes on in the background, as the video SDK's documentation asks.
- Optionally `UIViewControllerBasedStatusBarAppearance` set to `NO`: the video SDK shows and hides
  the status bar during the call.
- `RxScaleVideo` adds the Jitsi Meet SDK's frameworks to your app: the SDK itself, WebRTC and the
  Hermes JavaScript engine. Plan for tens of megabytes. Swift Package Manager clones Jitsi's
  release repository, which is large, so the first package resolution takes a while.

## Waiting room

The waiting room is the way into a video consultation without an appointment: the patient
queues, and the next free doctor takes them into a call. It is part of `RxScaleVideo`, as
`rxScale.waitingRoom` and the SwiftUI view `RxWaitingRoomView`.

```swift
import RxScaleCore
import RxScaleVideo

let waitingRoom = rxScale.waitingRoom

// Offer the waiting room when someone can take the patient.
let doctors = try await waitingRoom.onlineDoctors(shopUid: "your-shop-uid")

// Your backend knows the patient's profile uid from the Management API.
let entry = try await waitingRoom.register(
    shopUid: "your-shop-uid",
    patientProfileUid: patientProfileUid,
    visitReason: "Follow-up on my prescription" // optional, like preferredDoctorUid
)

RxWaitingRoomView(rx: rxScale, entry: entry) { event in
    switch event {
    case .allocated:
        break // the screen now shows the video call's pre-join screen
    case .video(let videoEvent):
        handleVideoEvent(videoEvent)
    case .rejoinRequested:
        registerAgain()
    case .timedOut, .cancelled, .left, .failed:
        break // the screen offers "Join the queue again"
    }
}
```

- `register` works for shops that let patients register themselves; otherwise, and for a patient
  or preferred doctor the shop does not know, it throws `RxError.notFound`. Each call adds an
  entry, so the SDK does not repeat a failed one. If your backend registers the patient through
  the Management API instead, make the entry from the queue uid it got:
  `WaitingRoomEntry(queueUid: queueUid)`.
- On a shop that lets patients register themselves, the patient's profile uid works like a
  password: whoever has it can register that patient in the waiting room, read and set the phone
  number, and get the video token. Hand it only to that patient's app, and do not log it. Where
  you can, register the patient from your backend through the Management API, so the app gets
  only the queue uid.
- The queue uid is the patient's credential for the entry: whoever has it can read the status,
  leave the queue and add a phone number. Keep it in memory and do not log it. The
  `description`, `debugDescription` and mirror of `WaitingRoomEntry` show `<redacted>` instead of
  the queue uid and the visit reason.
- **Keep the app open.** The screen reads the status every 15 seconds while the app is in the
  foreground, and not at all in the background. About two minutes after the patient leaves the
  app (two minutes after the last status read), doctors no longer see them in the waiting room
  until they come back; the entry keeps its place in the queue, and the next status read brings
  the patient back. When the app goes to the background, the screen says so. Back after more than
  two minutes, it checks the status before it shows a position again. If the server reports the
  entry as timed out, the screen shows "You lost your place in the queue" with "Join the queue
  again".
- When a doctor takes the patient, the screen loads the call (`joinPayload`) and shows the video
  call's pre-join screen, as `RxVideoCallView` does; its events arrive as `.video(_:)`. When the
  call's link expires on the pre-join screen, the screen loads a new one. A screen your app shows
  again for the same entry shows the same call and does not report `.allocated` again.
- The screen shows the place in the queue, the estimated wait, how many doctors are online, the
  visit reason, and a field for a phone number when none is on file. A number on file is never
  replaced: `setPhone` then throws `RxError.conflict`, and the screen shows the masked number on
  file. What the patient types stays in memory.
- "Leave the queue" takes the entry out of the queue (`leave`) and reports `.left`.
- The screen stops reading the status when it leaves the screen (`onDisappear`), for example when
  your app navigates away from it, and reads it again at once when it appears again. After more
  than two minutes off the screen, it checks the status before it shows a position again.
- For VoiceOver, the title is a heading, the place in the queue is one element that reads the
  number with its label, and a new place, the status and a connection problem are announced, and
  so is the warning about leaving the app when the patient comes back to it.
- The screen's texts are in English and German.

Without the screen, `updates(entry)` is a `WaitingRoomUpdates`, an `AsyncSequence` of `WaitingRoomStatus`
(`.waiting(position:estimatedWaitMinutes:doctorsOnline:)`, `.allocated`, `.timedOut`,
`.cancelled`). It starts reading when you start iterating it, not when you call `updates`. It
reads the status at once and then every 15 seconds while the app is in the foreground, nothing in
the background, and at once when the app returns (15 seconds after the last read at the earliest,
counted on a clock that goes on while the device sleeps). If your loop falls behind, it gets the
newest status, not a backlog. It finishes after `.allocated`, `.timedOut` or `.cancelled`. A read
that fails with `.network`, `.timeout`, `.rateLimited` or `.server` is skipped, and so is the API's
fixed `400 {"error": "Bad request"}`, which it answers for some failures of its own (`.validation`
with that message and no fields): the next read follows 15 seconds later, and the entry keeps its
place. Any other error finishes the sequence by throwing it.
Ending the iteration, by breaking out of the loop or dropping the iterator, or cancelling its task,
stops the reads, also while you keep the sequence. Each iteration starts over. A position from before a long stay
in the background is stale: wait for the next status before you show one. `status`,
`joinPayload`, `leave`, `phone` and `setPhone` are there for your own screens.

For UI automation, the waiting-room screen's accessibility identifiers are stable: the screen is
`rx_waiting_state_<state>` (`checking`, `waiting`, `connecting`, `connect_failed`, `timed_out`,
`cancelled`, `left`, `unavailable`), its elements `rx_waiting_logo`, `rx_waiting_title`,
`rx_waiting_status`, `rx_waiting_message`, `rx_waiting_position`, `rx_waiting_estimated_wait`,
`rx_waiting_doctors_online`, `rx_waiting_visit_reason`, `rx_waiting_keep_open`,
`rx_waiting_leave_warning`, `rx_waiting_reconnecting`, `rx_waiting_phone_on_file`,
`rx_waiting_phone_prompt`, `rx_waiting_phone_input`, `rx_waiting_phone_save`,
`rx_waiting_phone_error`, `rx_waiting_leave`, `rx_waiting_leave_failed`, `rx_waiting_retry` and
`rx_waiting_rejoin`. `rx_waiting_position`'s label is the number, such as `3`. After the
hand-over, the video call's `rx_video_*` identifiers apply.

## Privacy manifest

`RxScaleVideo` ships a privacy manifest (`PrivacyInfo.xcprivacy`), which Xcode adds to your app's
privacy report. It does not track. It declares the data it sends to the RxScale API, linked to the
patient and used for your app's own function: the phone number the waiting room asks for, and
health data (a waiting-room entry and its visit reason). The call's sound and picture go to the
video server only while the call runs. The manifest covers `RxScaleVideo` itself, not the Jitsi
Meet SDK's frameworks: check your app's privacy report for those. Your app's privacy details in App
Store Connect are still yours to complete.

## Verifying a release

Every release commit and version tag in this repository is signed with this SSH key
(fingerprint `SHA256:sdumAstf/kwim7krvQz1fAkJmDMgdKfMYzBejbwomAQ`):

```text
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPidTeL/tvgbOzM6ZkbX6wn31L4dIKCZa1nXbaokjmaN
```

To check a tag, name the key as an allowed signer and let Git verify the tag:

```bash
echo 'noreply@rxscale.com namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPidTeL/tvgbOzM6ZkbX6wn31L4dIKCZa1nXbaokjmaN' > allowed_signers
git -c gpg.ssh.allowedSignersFile=allowed_signers verify-tag v0.1.0
```

Git answers `Good "git" signature for noreply@rxscale.com`, followed by the fingerprint above.
GitHub shows these commits and tags as "Unverified", because the key belongs to no GitHub
account. `git verify-tag` is the check to rely on.

## Building from source

```bash
xcodebuild test -scheme RxScalePatientVideo -destination 'platform=iOS Simulator,name=iPhone 16'
```

Needs Xcode 16 or later on macOS and an iOS Simulator. On the Mac, `swift build` and `swift test`
resolve the package but stop when they plan the build, because the video SDK's package does not
build for macOS.

## License

Apache License 2.0, see [LICENSE](LICENSE) and [NOTICE](NOTICE).

`RxScaleVideo` depends on the Jitsi Meet SDK (Apache License 2.0), which Swift Package Manager
downloads from Jitsi's repository
[jitsi/jitsi-meet-ios-sdk-releases](https://github.com/jitsi/jitsi-meet-ios-sdk-releases); it is
not part of this repository. The Jitsi Meet SDK brings its own dependencies, such as React Native, Hermes and WebRTC, each
under its own licence. Your app ships them, so list them in your app's acknowledgements.

Questions and bug reports: open an issue in this repository.
