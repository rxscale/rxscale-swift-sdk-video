import Foundation
import XCTest
@testable import RxScaleVideo

/// The screen's texts in English and German, the same texts as on Android.
final class VideoStringsTests: XCTestCase {
    private let english: [VideoText: String] = [
        .defaultTitle: "Video consultation",
        .readyMessage: "The call uses your camera and microphone.",
        .join: "Join call",
        .inCall: "Call in progress",
        .cameraDenied: "Camera access is off",
        .microphoneDenied: "Microphone access is off",
        .cameraAndMicrophoneDenied: "Camera and microphone access are off",
        .deniedMessage: "Turn on access in Settings, then try again.",
        .openSettings: "Open settings",
        .tryAgain: "Try again",
        .expired: "This call link has expired",
        .expiredMessage: "Open the appointment again to join the call.",
        .offline: "You are offline",
        .offlineMessage: "Connect to the internet, then try again.",
    ]

    private let german: [VideoText: String] = [
        .defaultTitle: "Videosprechstunde",
        .readyMessage: "Für den Anruf werden Ihre Kamera und Ihr Mikrofon verwendet.",
        .join: "Anruf beitreten",
        .inCall: "Anruf läuft",
        .cameraDenied: "Kein Zugriff auf die Kamera",
        .microphoneDenied: "Kein Zugriff auf das Mikrofon",
        .cameraAndMicrophoneDenied: "Kein Zugriff auf Kamera und Mikrofon",
        .deniedMessage: "Erlauben Sie den Zugriff in den Einstellungen und versuchen Sie es dann erneut.",
        .openSettings: "Einstellungen öffnen",
        .tryAgain: "Erneut versuchen",
        .expired: "Der Link zu diesem Anruf ist abgelaufen",
        .expiredMessage: "Öffnen Sie den Termin erneut, um am Anruf teilzunehmen.",
        .offline: "Keine Internetverbindung",
        .offlineMessage: "Verbinden Sie sich mit dem Internet und versuchen Sie es dann erneut.",
    ]

    private func language(_ code: String) throws -> Bundle {
        let path = try XCTUnwrap(videoBundle.path(forResource: code, ofType: "lproj"), "\(code).lproj is in the bundle")
        return try XCTUnwrap(Bundle(path: path))
    }

    func testEveryTextIsInEnglish() throws {
        let bundle = try language("en")
        XCTAssertEqual(english.count, VideoText.allCases.count)
        for text in VideoText.allCases {
            XCTAssertEqual(localizedText(text, bundle: bundle), english[text], text.rawValue)
        }
    }

    func testEveryTextIsInGerman() throws {
        let bundle = try language("de")
        XCTAssertEqual(german.count, VideoText.allCases.count)
        for text in VideoText.allCases {
            XCTAssertEqual(localizedText(text, bundle: bundle), german[text], text.rawValue)
        }
    }

    func testTheStringsFilesHoldExactlyTheScreensTexts() throws {
        let keys = Set(VideoText.allCases.map { $0.rawValue })
        XCTAssertEqual(keys.count, 14)
        for code in ["en", "de"] {
            let bundle = try language(code)
            let path = try XCTUnwrap(bundle.path(forResource: "Localizable", ofType: "strings"), code)
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String], code)
            XCTAssertEqual(Set(table.keys), keys, code)
        }
    }
}
