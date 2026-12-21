import SwiftUI
@_spi(RxScaleInternal) import RxScaleCore
@_spi(RxScaleInternal) import RxScaleUI

/// The logo's height on the pre-join screen; its width follows the image.
private let logoHeight: CGFloat = 40

/// The pre-join screen for `content`, in the app's theme. Its content carries `stateIdentifier`.
struct PreJoinScreen: View {
    let title: String
    let content: PreJoinContent
    let stateIdentifier: String
    let onAction: @MainActor (PreJoinAction) -> Void

    @Environment(\.rxScaleColors) private var colors
    @Environment(\.rxScaleLogo) private var logo
    @Environment(\.rxScaleFont) private var font

    var body: some View {
        let style = preJoinStyle(content, colors: colors)
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    if let logo = logo {
                        logo.image
                            .resizable()
                            .scaledToFit()
                            .frame(height: logoHeight)
                            .accessibilityLabel(Text(logo.accessibilityLabel))
                            .accessibilityIdentifier(PreJoinIdentifier.logo)
                        Spacer().frame(height: 24)
                    }
                    Text(title)
                        .font(themedFont(font, style: .title2, weight: .bold))
                        .foregroundStyle(style.title)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(PreJoinIdentifier.title)
                    Spacer().frame(height: 12)
                    if let headline = content.headline {
                        Text(localizedText(headline))
                            .font(themedFont(font, style: .headline, weight: .medium))
                            .foregroundStyle(style.headline)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier(PreJoinIdentifier.status)
                        Spacer().frame(height: 4)
                    }
                    Text(localizedText(content.message))
                        .font(themedFont(font, style: .subheadline, weight: .regular))
                        .foregroundStyle(style.message)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier(PreJoinIdentifier.message)
                    if !content.buttons.isEmpty {
                        Spacer().frame(height: 32)
                        VStack(spacing: 12) {
                            ForEach(content.buttons.indices, id: \.self) { index in
                                let button = content.buttons[index]
                                Button {
                                    onAction(button.action)
                                } label: {
                                    Text(localizedText(button.label))
                                        .font(themedFont(font, style: .body, weight: .medium))
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                }
                                .buttonStyle(PreJoinButtonStyle(colors: style.buttons[index]))
                                .disabled(!button.enabled)
                                .accessibilityIdentifier(preJoinButtonIdentifier(button))
                            }
                        }
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                // The content is a container that carries the state's identifier for UI automation.
                // It sits inside the scroll view, which is the element an identifier the app sets on
                // RxVideoCallView names, so the app's identifier cannot replace this one.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(stateIdentifier)
            }
        }
        .background {
            style.background.ignoresSafeArea()
        }
    }
}

/// The colours the pre-join screen draws its content with, from the app's resolved theme.
struct PreJoinStyle: Equatable {
    struct ButtonColors: Equatable {
        var fill: Color
        var foreground: Color
        var border: Color
    }

    var background: Color
    var title: Color
    var headline: Color
    var message: Color
    /// One per button of the content, in the same order.
    var buttons: [ButtonColors]
}

/// The colours for `content`: the theme's background, text colours for the title and the message,
/// the error colour for a headline that reports a failure, and for each button either the primary
/// colour with `onPrimary` text (prominent) or an outline in the border colour with text-coloured
/// text.
func preJoinStyle(_ content: PreJoinContent, colors: RxResolvedColors) -> PreJoinStyle {
    PreJoinStyle(
        background: colors.background,
        title: colors.text,
        headline: content.headlineIsError ? colors.error : colors.text,
        message: colors.textSecondary,
        buttons: content.buttons.map { (button) -> PreJoinStyle.ButtonColors in
            if button.prominent {
                return PreJoinStyle.ButtonColors(fill: colors.primary, foreground: colors.onPrimary, border: .clear)
            }
            return PreJoinStyle.ButtonColors(fill: .clear, foreground: colors.text, border: colors.border)
        }
    )
}

/// A pre-join button in `colors`; the waiting-room screen uses it too.
struct PreJoinButtonStyle: ButtonStyle {
    let colors: PreJoinStyle.ButtonColors

    func makeBody(configuration: Configuration) -> some View {
        PreJoinButtonBody(configuration: configuration, colors: colors)
    }
}

struct PreJoinButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let colors: PreJoinStyle.ButtonColors

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        configuration.label
            .padding(.horizontal, 16)
            .foregroundStyle(colors.foreground)
            .background {
                shape.fill(colors.fill)
            }
            .overlay {
                shape.stroke(colors.border, lineWidth: 1)
            }
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
    }
}

enum TextWeight {
    case regular
    case medium
    case bold
}

/// The app's `RxFont` in `weight`, scaled with Dynamic Type like `style`; the system font without one.
func themedFont(_ font: RxFont?, style: Font.TextStyle, weight: TextWeight) -> Font {
    guard let font = font else {
        switch weight {
        case .regular:
            return Font.system(style)
        case .medium:
            return Font.system(style).weight(.medium)
        case .bold:
            return Font.system(style).weight(.bold)
        }
    }
    let name: String
    switch weight {
    case .regular:
        name = font.regular
    case .medium:
        name = font.medium
    case .bold:
        name = font.bold
    }
    return Font.custom(name, size: defaultSize(of: style), relativeTo: style)
}

/// The size of `style` at the default Dynamic Type setting.
private func defaultSize(of style: Font.TextStyle) -> CGFloat {
    switch style {
    case .largeTitle:
        return 34
    case .title2:
        return 22
    case .subheadline:
        return 15
    default:
        return 17
    }
}
