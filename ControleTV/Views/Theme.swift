import SwiftUI
import UIKit

enum RemoteTheme {
    static let background = Color.black
    static let surface = Color(white: 0.11)            // #1C1C1E
    static let keyCap = Color(white: 0.11)             // #1C1C1E
    static let keyCapPressed = Color(white: 0.17)      // #2C2C2E
    static let chip = Color(red: 0.094, green: 0.094, blue: 0.102)      // #18181A
    static let padTop = Color(red: 0.106, green: 0.106, blue: 0.118)    // #1B1B1E
    static let padBottom = Color(red: 0.075, green: 0.075, blue: 0.082) // #131315
    static let dpadWell = Color(white: 0.08)
    static let powerRed = Color(red: 1.0, green: 0.271, blue: 0.227)    // #FF453A
    static let inkPrimary = Color.white.opacity(0.95)
    static let inkSecondary = Color.white.opacity(0.50)
    static let inkTertiary = Color.white.opacity(0.30)

    static let rimGradient = LinearGradient(
        colors: [
            Color.white.opacity(0.14),
            Color.white.opacity(0.03)
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    static let subtleRim = Color.white.opacity(0.06)
}

enum Haptics {
    @MainActor static func light() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.prepare()
        gen.impactOccurred()
    }

    @MainActor static func medium() {
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.prepare()
        gen.impactOccurred()
    }

    @MainActor static func heavy() {
        let gen = UIImpactFeedbackGenerator(style: .heavy)
        gen.prepare()
        gen.impactOccurred()
    }

    @MainActor static func selection() {
        let gen = UISelectionFeedbackGenerator()
        gen.prepare()
        gen.selectionChanged()
    }
}

/// Apple-style press: spring scale down, slight lift of the surface.
struct AppleButtonStyle: ButtonStyle {
    enum Shape { case circle, capsule, rounded(CGFloat) }

    var shape: Shape = .circle
    var fill: Color = RemoteTheme.surface
    var pressedFill: Color = RemoteTheme.keyCapPressed
    var rim: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(background(pressed: configuration.isPressed))
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }

    @ViewBuilder
    private func background(pressed: Bool) -> some View {
        let color = pressed ? pressedFill : fill
        switch shape {
        case .circle:
            Circle()
                .fill(color)
                .overlay(Circle().stroke(RemoteTheme.rimGradient, lineWidth: rim ? 0.5 : 0))
        case .capsule:
            Capsule()
                .fill(color)
                .overlay(Capsule().stroke(RemoteTheme.rimGradient, lineWidth: rim ? 0.5 : 0))
        case .rounded(let r):
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(color)
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).stroke(RemoteTheme.rimGradient, lineWidth: rim ? 0.5 : 0))
        }
    }
}

/// Kept for secondary sheets.
struct TactileButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 18
    var isCircle: Bool = false
    var fillColor: Color = RemoteTheme.keyCap
    var pressedColor: Color = RemoteTheme.keyCapPressed
    var borderColor: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Group {
                    if isCircle {
                        Circle()
                            .fill(configuration.isPressed ? pressedColor : fillColor)
                            .overlay(Circle().stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(configuration.isPressed ? pressedColor : fillColor)
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .stroke(borderColor ?? Color.clear, lineWidth: borderColor == nil ? 0 : 0.5)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .stroke(RemoteTheme.rimGradient, lineWidth: 0.5)
                            )
                    }
                }
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
