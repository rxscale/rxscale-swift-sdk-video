import Foundation
import XCTest
@testable import RxScaleVideo

/// The waiting-room screen's texts in English and German, the same texts as on Android.
final class WaitingRoomStringsTests: XCTestCase {
    private let english: [WaitingText: String] = [
        .title: "Waiting room",
        .checking: "Checking your place in the queue…",
        .positionLabel: "Your place in the queue",
        .estimatedWait: "Estimated wait: %ld min",
        .next: "You are next.",
        .doctorsOnline: "Doctors online: %ld",
        .noDoctorsOnline: "No doctor is online at the moment.",
        .visitReason: "Reason for your visit: %@",
        .keepOpen: "Keep this app open while you wait. The video call starts here.",
        .leaveWarning: "You left the app. After about two minutes away, doctors no longer see you in the waiting room "
            + "until you come back. You keep your place in the queue.",
        .reconnecting: "Connection problem. Trying again…",
        .phoneOnFile: "The practice can reach you at %@.",
        .phonePrompt: "Add a phone number so the practice can reach you if the video call fails.",
        .phoneLabel: "Phone number",
        .phoneSave: "Save number",
        .phoneInvalid: "Enter a phone number with 5 to 20 characters.",
        .phoneFailed: "The number could not be saved. Try again.",
        .leave: "Leave the queue",
        .leaveFailed: "You could not leave the queue. Try again.",
        .connecting: "A doctor is ready for you",
        .connectingMessage: "Loading the video call…",
        .connectFailed: "The video call could not be loaded",
        .connectFailedMessage: "Check your connection, then try again. The doctor is waiting for you.",
        .connectFailedOtherMessage: "Try again in a moment. The doctor is waiting for you.",
        .callExpired: "The link to the video call has expired",
        .callExpiredMessage: "Check the date and time of your device, then try again.",
        .tryAgain: "Try again",
        .timedOut: "You lost your place in the queue",
        .timedOutMessage: "You were away from the app for too long.",
        .cancelled: "Your place in the queue was cancelled",
        .left: "You left the queue",
        .endedMessage: "You are no longer in the queue.",
        .unavailable: "This place in the queue is not available",
        .rejoin: "Join the queue again",
    ]

    private let german: [WaitingText: String] = [
        .title: "Wartezimmer",
        .checking: "Ihr Platz in der Warteschlange wird geprüft …",
        .positionLabel: "Ihr Platz in der Warteschlange",
        .estimatedWait: "Geschätzte Wartezeit: %ld Min.",
        .next: "Sie sind als Nächstes an der Reihe.",
        .doctorsOnline: "Ärztinnen und Ärzte online: %ld",
        .noDoctorsOnline: "Im Moment ist keine Ärztin und kein Arzt online.",
        .visitReason: "Grund Ihres Besuchs: %@",
        .keepOpen: "Lassen Sie diese App geöffnet, während Sie warten. Der Videoanruf beginnt hier.",
        .leaveWarning: "Sie haben die App verlassen. Nach etwa zwei Minuten außerhalb der App sehen Ärztinnen und Ärzte "
            + "Sie im Wartezimmer erst wieder, wenn Sie zurückkommen. Ihr Platz in der Warteschlange bleibt erhalten.",
        .reconnecting: "Verbindungsproblem. Neuer Versuch …",
        .phoneOnFile: "Die Praxis erreicht Sie unter %@.",
        .phonePrompt: "Geben Sie eine Telefonnummer an, damit die Praxis Sie erreicht, falls der Videoanruf nicht klappt.",
        .phoneLabel: "Telefonnummer",
        .phoneSave: "Nummer speichern",
        .phoneInvalid: "Geben Sie eine Telefonnummer mit 5 bis 20 Zeichen ein.",
        .phoneFailed: "Die Nummer konnte nicht gespeichert werden. Versuchen Sie es erneut.",
        .leave: "Warteschlange verlassen",
        .leaveFailed: "Sie konnten die Warteschlange nicht verlassen. Versuchen Sie es erneut.",
        .connecting: "Eine Ärztin oder ein Arzt ist bereit",
        .connectingMessage: "Der Videoanruf wird geladen …",
        .connectFailed: "Der Videoanruf konnte nicht geladen werden",
        .connectFailedMessage: "Prüfen Sie Ihre Verbindung und versuchen Sie es dann erneut. Die Ärztin oder der Arzt wartet auf Sie.",
        .connectFailedOtherMessage: "Versuchen Sie es gleich noch einmal. Die Ärztin oder der Arzt wartet auf Sie.",
        .callExpired: "Der Link zum Videoanruf ist abgelaufen",
        .callExpiredMessage: "Prüfen Sie Datum und Uhrzeit Ihres Geräts und versuchen Sie es dann erneut.",
        .tryAgain: "Erneut versuchen",
        .timedOut: "Sie haben Ihren Platz in der Warteschlange verloren",
        .timedOutMessage: "Sie waren zu lange nicht in der App.",
        .cancelled: "Ihr Platz in der Warteschlange wurde storniert",
        .left: "Sie haben die Warteschlange verlassen",
        .endedMessage: "Sie sind nicht mehr in der Warteschlange.",
        .unavailable: "Dieser Platz in der Warteschlange ist nicht verfügbar",
        .rejoin: "Erneut anstellen",
    ]

    func testEveryTextIsInEnglish() throws {
        let bundle = try languageBundle("en")
        XCTAssertEqual(english.count, WaitingText.allCases.count)
        for text in WaitingText.allCases {
            XCTAssertEqual(waitingText(text, bundle: bundle), english[text], text.rawValue)
        }
    }

    func testEveryTextIsInGerman() throws {
        let bundle = try languageBundle("de")
        XCTAssertEqual(german.count, WaitingText.allCases.count)
        for text in WaitingText.allCases {
            XCTAssertEqual(waitingText(text, bundle: bundle), german[text], text.rawValue)
        }
    }

    func testTheWaitingRoomTableHoldsExactlyTheScreensTexts() throws {
        let keys = Set(WaitingText.allCases.map { $0.rawValue })
        XCTAssertEqual(keys.count, 34)
        for code in ["en", "de"] {
            let bundle = try languageBundle(code)
            let path = try XCTUnwrap(bundle.path(forResource: "WaitingRoom", ofType: "strings"), code)
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String], code)
            XCTAssertEqual(Set(table.keys), keys, code)
        }
    }

    func testTheNumbersAndTheVisitReasonGoIntoTheirTexts() throws {
        let english = try languageBundle("en")
        let german = try languageBundle("de")
        XCTAssertEqual(waitingText(.estimatedWait, 45, bundle: english), "Estimated wait: 45 min")
        XCTAssertEqual(waitingText(.doctorsOnline, 2, bundle: german), "Ärztinnen und Ärzte online: 2")
        XCTAssertEqual(waitingText(.visitReason, "Medication review", bundle: english), "Reason for your visit: Medication review")
        XCTAssertEqual(waitingText(.phoneOnFile, "***0100", bundle: german), "Die Praxis erreicht Sie unter ***0100.")
    }
}
