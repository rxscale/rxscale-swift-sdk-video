# Changelog

## 0.1.0 — 2026-12-21

### Features

- `RxScaleVideo` ships a privacy manifest (`PrivacyInfo.xcprivacy`) that declares the data it sends to the RxScale API (the waiting room's phone number and health data), and no tracking. Xcode adds it to your app's privacy report.

- First release of the `RxScaleVideo` library (iOS 16, Xcode 16 or later) with the SwiftUI view `RxVideoCallView(rx:payload:onEvent:)`. It shows a pre-join screen in your theme, asks for the camera and the microphone, and then shows the call. `onEvent` receives `.joined`, `.left` or `.failed` with `.cameraDenied`, `.microphoneDenied`, `.offline`, `.tokenExpired` or `.sdk(message)`. Identifiers: `rx_video_*`. Built on the Jitsi Meet SDK 13.3.3 (Lite); see the README for the usage descriptions.

- `WaitingRoomClient.updates(_:)` returns `WaitingRoomUpdates`, an `AsyncSequence` of `WaitingRoomStatus`, instead of an `AsyncThrowingStream`. Breaking out of a `for try await` loop over it, or dropping its iterator, now stops the status reads also while your app keeps the sequence, for example in a property. Before, the reads went on every 15 seconds and kept the patient visible to doctors.

- New waiting room in `RxScaleVideo` for consultations without an appointment: `rxScale.waitingRoom` (`register`, `status`, `updates`, `joinPayload`, `leave`, `phone`, `setPhone`, `onlineDoctors`) and the SwiftUI view `RxWaitingRoomView(rx:entry:onEvent:)`. `updates` reads the status every 15 seconds while the app is in the foreground. The screen warns when the app goes to the background and hands over to the video call when a doctor takes the patient. Its identifiers are `rx_waiting_*`.

### Fixes

- The README and the NOTICE file link the Jitsi repository your package manager downloads the Jitsi Meet SDK from, and the README says that the Jitsi Meet SDK brings its own dependencies (React Native, Hermes, WebRTC) under their own licences, which your app's acknowledgements must list.

- The README explains how to check that a release tag is signed by RxScale: it lists the SSH key that signs every release commit and tag, and the `git verify-tag` command that checks it.

<!-- released-fragments: cb589a20427a4a61,6d1e42438764d683,42a1496fa5595ffb,24592274084315d7,30aa08d8c983db72,2f2d36d5d8e66030 -->
