import SwiftUI
import XCTest
@_spi(RxScaleInternal) import RxScaleCore
@_spi(RxScaleInternal) import RxScaleUI
@testable import RxScaleVideo

/// A colour from `0xRRGGBB` in sRGB, as the core package's theme tests write them.
private func hex(_ value: UInt32) -> Color {
    Color(
        .sRGB,
        red: Double((value >> 16) & 0xFF) / 255,
        green: Double((value >> 8) & 0xFF) / 255,
        blue: Double(value & 0xFF) / 255,
        opacity: 1
    )
}

/// Records the colours a screen inside `rxScaleTheme(_:)` reads, while SwiftUI evaluates `body`.
private final class ColorsReading {
    var colors: RxResolvedColors?

    func record(_ colors: RxResolvedColors) {
        self.colors = colors
    }
}

private struct ColorsProbe: View {
    let reading: ColorsReading

    @Environment(\.rxScaleColors) private var colors

    var body: some View {
        let _ = reading.record(colors)
        Color.clear.frame(width: 1, height: 1)
    }
}

/// The colours the pre-join screen draws with, from a customer's `RxTheme` whose colours are all
/// different from each other, in light and dark mode, resolved the way the screen gets them: by
/// `rxScaleTheme(_:)`. A swapped colour fails here.
final class PreJoinStyleTests: XCTestCase {
    private struct Palette {
        let primary: UInt32
        let onPrimary: UInt32
        let background: UInt32
        let text: UInt32
        let textSecondary: UInt32
        let border: UInt32
        let error: UInt32

        var colors: RxColors {
            RxColors(
                primary: hex(primary),
                onPrimary: hex(onPrimary),
                background: hex(background),
                surface: hex(0xFFFFFE),
                text: hex(text),
                textSecondary: hex(textSecondary),
                border: hex(border),
                error: hex(error)
            )
        }
    }

    private let light = Palette(
        primary: 0x0B5FFF,
        onPrimary: 0xFFFFFF,
        background: 0xF4F7FB,
        text: 0x101828,
        textSecondary: 0x475467,
        border: 0xD0D5DD,
        error: 0xB42318
    )

    private let dark = Palette(
        primary: 0x8AB4FF,
        onPrimary: 0x000000,
        background: 0x0B1220,
        text: 0xF2F4F7,
        textSecondary: 0x98A2B3,
        border: 0x344054,
        error: 0xF97066
    )

    /// The colours `rxScaleTheme(_:)` gives the screens for the customer's theme. `ImageRenderer`
    /// evaluates the probe's `body` synchronously.
    @MainActor
    private func resolved(darkTheme: Bool) -> RxResolvedColors? {
        let rx = RxScale(configuration: RxScaleConfiguration(theme: RxTheme(colors: light.colors, darkColors: dark.colors)))
        let reading = ColorsReading()
        let renderer = ImageRenderer(
            content: ColorsProbe(reading: reading)
                .rxScaleTheme(rx)
                .environment(\.colorScheme, darkTheme ? .dark : .light)
        )
        _ = renderer.cgImage
        return reading.colors
    }

    @MainActor
    private func check(darkTheme: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expected = darkTheme ? dark : light
        guard let colors = resolved(darkTheme: darkTheme) else {
            return XCTFail("the theme's colours were not read", file: file, line: line)
        }
        let mode = darkTheme ? "dark" : "light"
        let filled = PreJoinStyle.ButtonColors(
            fill: hex(expected.primary),
            foreground: hex(expected.onPrimary),
            border: .clear
        )
        let outlined = PreJoinStyle.ButtonColors(
            fill: .clear,
            foreground: hex(expected.text),
            border: hex(expected.border)
        )

        let offline = preJoinStyle(preJoinContent(for: .offline), colors: colors)
        XCTAssertEqual(offline.background, hex(expected.background), mode, file: file, line: line)
        XCTAssertEqual(offline.title, hex(expected.text), mode, file: file, line: line)
        XCTAssertEqual(offline.headline, hex(expected.error), "a failure is in the error colour (\(mode))", file: file, line: line)
        XCTAssertEqual(offline.message, hex(expected.textSecondary), mode, file: file, line: line)
        XCTAssertEqual(offline.buttons, [filled], "Try again is filled in the primary colour (\(mode))", file: file, line: line)

        let denied = preJoinStyle(preJoinContent(for: .cameraDenied), colors: colors)
        XCTAssertEqual(denied.headline, hex(expected.error), mode, file: file, line: line)
        XCTAssertEqual(denied.buttons, [filled, outlined], "Open settings filled, Try again outlined (\(mode))", file: file, line: line)

        let ready = preJoinStyle(preJoinContent(for: .ready), colors: colors)
        XCTAssertEqual(ready.buttons, [filled], "Join call is filled in the primary colour (\(mode))", file: file, line: line)
        XCTAssertEqual(ready.background, hex(expected.background), mode, file: file, line: line)
    }

    @MainActor
    func testDrawsTheCustomersLightColours() {
        check(darkTheme: false)
    }

    @MainActor
    func testDrawsTheCustomersDarkColours() {
        check(darkTheme: true)
    }

    @MainActor
    func testANonFailureHeadlineIsInTheTextColour() throws {
        let content = PreJoinContent(headline: .expired, headlineIsError: false, message: .expiredMessage, buttons: [])
        let colors = try XCTUnwrap(resolved(darkTheme: false))
        XCTAssertEqual(preJoinStyle(content, colors: colors).headline, hex(light.text))
    }
}
