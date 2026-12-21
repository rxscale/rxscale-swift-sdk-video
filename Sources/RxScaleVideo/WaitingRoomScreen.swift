import SwiftUI
@_spi(RxScaleInternal) import RxScaleCore
@_spi(RxScaleInternal) import RxScaleUI

/// The logo's height on the waiting-room screen; its width follows the image.
private let logoHeight: CGFloat = 40

/// The waiting-room screen for `content`, in the app's theme. Its content carries the state's
/// identifier.
struct WaitingRoomScreen: View {
    let content: WaitingRoomContent
    @Binding var phoneInput: String
    let onAction: @MainActor (WaitingRoomAction) -> Void

    @Environment(\.rxScaleColors) private var colors
    @Environment(\.rxScaleLogo) private var logo
    @Environment(\.rxScaleFont) private var font

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    if let logo = logo {
                        logo.image
                            .resizable()
                            .scaledToFit()
                            .frame(height: logoHeight)
                            .accessibilityLabel(Text(logo.accessibilityLabel))
                            .accessibilityIdentifier(WaitingRoomIdentifier.logo)
                        Spacer().frame(height: 24)
                    }
                    Text(content.title)
                        .font(themedFont(font, style: .title2, weight: .bold))
                        .foregroundStyle(colors.text)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(WaitingRoomIdentifier.title)
                    Spacer().frame(height: 16)
                    ForEach(content.items) { item in
                        itemView(item)
                            .padding(.top, item.spacingBefore)
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                // As on the pre-join screen: the content is a container that carries the state's
                // identifier, inside the scroll view, which is the element an identifier the app
                // sets on RxWaitingRoomView names; the app's identifier cannot replace this one.
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(content.stateIdentifier)
            }
        }
        .background {
            colors.background.ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func itemView(_ item: WaitingRoomItem) -> some View {
        switch item.kind {
        case .line(let text, let style):
            Text(text)
                .font(lineFont(style))
                .foregroundStyle(lineColor(style))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(item.id)
        case .place(let position, let label):
            // The number and its label are one element for screen readers ("3, Your place in the
            // queue"). The identifier stays on the number, whose own text is the number: UI
            // automation reads it from there.
            VStack(spacing: 4) {
                Text(verbatim: String(position))
                    .font(themedFont(font, style: .largeTitle, weight: .bold))
                    .foregroundStyle(colors.primary)
                    .accessibilityValue(Text(label))
                    .accessibilityIdentifier(item.id)
                Text(label)
                    .font(themedFont(font, style: .headline, weight: .medium))
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
        case .phoneField(let label, let enabled, let invalid):
            TextField(label, text: $phoneInput)
                .phoneNumberKeyboard()
                .font(themedFont(font, style: .body, weight: .regular))
                .foregroundStyle(colors.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(invalid ? colors.error : colors.border, lineWidth: 1)
                }
                .disabled(!enabled)
                .accessibilityIdentifier(item.id)
        case .button(let label, let action, let prominent, let enabled):
            Button {
                onAction(action)
            } label: {
                Text(label)
                    .font(themedFont(font, style: .body, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(PreJoinButtonStyle(colors: buttonColors(prominent: prominent)))
            .disabled(!enabled)
            .accessibilityIdentifier(item.id)
        }
    }

    private func lineFont(_ style: WaitingLineStyle) -> Font {
        switch style {
        case .status, .failure:
            return themedFont(font, style: .headline, weight: .medium)
        case .body, .secondary, .warning:
            return themedFont(font, style: .subheadline, weight: .regular)
        }
    }

    private func lineColor(_ style: WaitingLineStyle) -> Color {
        switch style {
        case .status, .body:
            return colors.text
        case .failure, .warning:
            return colors.error
        case .secondary:
            return colors.textSecondary
        }
    }

    /// The main action in the primary colour with `onPrimary` text; the others outlined in the
    /// border colour with text-coloured text, as on the pre-join screen.
    private func buttonColors(prominent: Bool) -> PreJoinStyle.ButtonColors {
        if prominent {
            return PreJoinStyle.ButtonColors(fill: colors.primary, foreground: colors.onPrimary, border: .clear)
        }
        return PreJoinStyle.ButtonColors(fill: .clear, foreground: colors.text, border: colors.border)
    }
}

private extension View {
    /// The phone pad, and the phone number for AutoFill.
    func phoneNumberKeyboard() -> some View {
        #if os(iOS)
        return keyboardType(.phonePad).textContentType(.telephoneNumber)
        #else
        return self
        #endif
    }
}
