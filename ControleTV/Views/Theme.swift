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

    // MARK: v1.4 anodized materials
    static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
    static let obsidian = rgb(0x050507)
    static let studioLight = rgb(0x14141A)
    static let keyTop = rgb(0x222226)
    static let keyBottom = rgb(0x18181B)
    static let keyPressedTop = rgb(0x2E2E34)
    static let keyPressedBottom = rgb(0x26262B)
    static let tileTop = rgb(0x1E1E22)
    static let tileBottom = rgb(0x17171A)
    static let tilePressedTop = rgb(0x2A2A30)
    static let tilePressedBottom = rgb(0x222227)
    static let padRecessTop = rgb(0x121215)
    static let padRecessBottom = rgb(0x0E0E10)
    static let ringTop = rgb(0x1F1F24)
    static let ringBottom = rgb(0x161619)
    static let okTop = rgb(0x2A2A30)
    static let okBottom = rgb(0x1F1F24)

    static func vertical(_ top: Color, _ bottom: Color) -> LinearGradient {
        LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
    }

    static let specularRim = LinearGradient(
        colors: [Color.white.opacity(0.14), Color.white.opacity(0.03)],
        startPoint: .top,
        endPoint: .bottom
    )
}

/// Deep obsidian canvas with a very subtle studio light at the top center.
struct ObsidianBackground: View {
    var body: some View {
        ZStack {
            RemoteTheme.obsidian
            RadialGradient(
                colors: [RemoteTheme.studioLight.opacity(0.55), Color.black.opacity(0.0)],
                center: UnitPoint(x: 0.5, y: 0.0),
                startRadius: 0,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }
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
    /// v1.4 anodized gradient material with specular rim and ambient shadow.
    var material: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(background(pressed: configuration.isPressed))
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }

    @ViewBuilder
    private func background(pressed: Bool) -> some View {
        let color = pressed ? pressedFill : fill
        let top: Color = material ? (pressed ? RemoteTheme.keyPressedTop : RemoteTheme.keyTop) : color
        let bottom: Color = material ? (pressed ? RemoteTheme.keyPressedBottom : RemoteTheme.keyBottom) : color
        let stroke = material ? RemoteTheme.specularRim : RemoteTheme.rimGradient
        let lw: CGFloat = rim ? (material ? 0.6 : 0.5) : 0
        Group {
            switch shape {
            case .circle:
                Circle()
                    .fill(RemoteTheme.vertical(top, bottom))
                    .overlay(Circle().stroke(stroke, lineWidth: lw))
            case .capsule:
                Capsule()
                    .fill(RemoteTheme.vertical(top, bottom))
                    .overlay(Capsule().stroke(stroke, lineWidth: lw))
            case .rounded(let r):
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(RemoteTheme.vertical(top, bottom))
                    .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).stroke(stroke, lineWidth: lw))
            }
        }
        .shadow(color: Color.black.opacity(material ? (pressed ? 0.25 : 0.45) : 0), radius: material ? 8 : 0, y: material ? 4 : 0)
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
