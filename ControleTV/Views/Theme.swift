import SwiftUI
import UIKit

enum RemoteTheme {
    static let background = Color(red: 0.051, green: 0.055, blue: 0.067)       // #0D0E11
    static let surface = Color(red: 0.090, green: 0.098, blue: 0.118)          // #17191E
    static let keyCap = Color(red: 0.118, green: 0.129, blue: 0.157)           // #1E2128
    static let keyCapPressed = Color(red: 0.165, green: 0.180, blue: 0.216)    // #2A2E37
    static let dpadWell = Color(red: 0.075, green: 0.082, blue: 0.098)         // #131519
    static let powerRed = Color(red: 0.937, green: 0.267, blue: 0.267)         // #EF4444
    static let inkPrimary = Color(red: 0.957, green: 0.961, blue: 0.969)       // #F4F5F7
    static let inkSecondary = Color(red: 0.557, green: 0.584, blue: 0.639)     // #8E95A3
    static let inkTertiary = Color(red: 0.361, green: 0.384, blue: 0.439)      // #5C6270

    static let rimGradient = LinearGradient(
        colors: [
            Color.white.opacity(0.14),
            Color.white.opacity(0.03)
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    static let subtleRim = Color.white.opacity(0.08)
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
                            .overlay(
                                Circle()
                                    .stroke(borderColor ?? Color.clear, lineWidth: borderColor == nil ? 0 : 1)
                            )
                            .overlay(
                                Circle()
                                    .stroke(RemoteTheme.rimGradient, lineWidth: 1)
                            )
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(configuration.isPressed ? pressedColor : fillColor)
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .stroke(borderColor ?? Color.clear, lineWidth: borderColor == nil ? 0 : 1)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .stroke(RemoteTheme.rimGradient, lineWidth: 1)
                            )
                    }
                }
            )
            .shadow(
                color: Color.black.opacity(configuration.isPressed ? 0.15 : 0.42),
                radius: configuration.isPressed ? 2 : 8,
                x: 0,
                y: configuration.isPressed ? 1 : 4
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
