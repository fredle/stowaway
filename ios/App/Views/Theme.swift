import SwiftUI
import UIKit

/// Colours, spacing, string helpers and button styles shared by the screens.
enum Theme {
    static let background = Color(red: 20.0 / 255, green: 22.0 / 255, blue: 26.0 / 255)
    static let card = Color(red: 42.0 / 255, green: 47.0 / 255, blue: 56.0 / 255)
    static let border = Color(red: 60.0 / 255, green: 67.0 / 255, blue: 80.0 / 255)
    static let text = Color(red: 238.0 / 255, green: 240.0 / 255, blue: 243.0 / 255)
    static let secondary = Color(red: 184.0 / 255, green: 190.0 / 255, blue: 201.0 / 255)
    static let accent = Color(red: 232.0 / 255, green: 178.0 / 255, blue: 58.0 / 255)
    static let accentText = Color(red: 27.0 / 255, green: 22.0 / 255, blue: 8.0 / 255)
    static let miss = Color(red: 255.0 / 255, green: 90.0 / 255, blue: 77.0 / 255)

    static let padding: CGFloat = 16
    static let corner: CGFloat = 16

    /// Localised string for a String Catalog key.
    static func loc(_ key: String) -> String {
        NSLocalizedString(key, comment: "")
    }

    /// Localised format string with arguments (use positional specifiers such as %1$@).
    static func format(_ key: String, _ args: CVarArg...) -> String {
        String(format: NSLocalizedString(key, comment: ""), arguments: args)
    }

    struct PrimaryButtonStyle: ButtonStyle {
        var large = false
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(large ? Font.title2.weight(.bold) : Font.headline)
                .foregroundStyle(Theme.accentText)
                .padding(.vertical, large ? 18 : 12)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
                .background(Theme.accent.opacity(isEnabled ? 1 : 0.4),
                            in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
        }
    }

    struct SecondaryButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(Theme.text)
                .padding(.vertical, 10)
                .padding(.horizontal, 14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
        }
    }
}

/// Small wrappers around the system feedback generators.
enum Haptics {
    @MainActor static func found() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    @MainActor static func miss() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @MainActor static func timeOut() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
