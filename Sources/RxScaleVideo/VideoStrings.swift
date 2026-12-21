import Foundation

/// The texts of the video screens, by their keys in `Localizable.strings` (English and German).
enum VideoText: String, CaseIterable, Hashable {
    case defaultTitle = "default_title"
    case readyMessage = "ready_message"
    case join
    case inCall = "in_call"
    case cameraDenied = "camera_denied"
    case microphoneDenied = "microphone_denied"
    case cameraAndMicrophoneDenied = "camera_and_microphone_denied"
    case deniedMessage = "denied_message"
    case openSettings = "open_settings"
    case tryAgain = "try_again"
    case expired
    case expiredMessage = "expired_message"
    case offline
    case offlineMessage = "offline_message"
}

/// The bundle with the module's resources.
let videoBundle: Bundle = .module

/// `text` in the app's language, when the module has it, otherwise in English.
func localizedText(_ text: VideoText, bundle: Bundle = videoBundle) -> String {
    bundle.localizedString(forKey: text.rawValue, value: nil, table: nil)
}
