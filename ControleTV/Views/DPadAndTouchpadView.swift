import SwiftUI

struct DPadAndTouchpadView: View {
    let mode: NavigationInputMode
    let brand: TVBrand
    let onKey: (RemoteKey) -> Void
    let onMoveCursor: (Int, Int) -> Void
    let onClickCursor: () -> Void

    @State private var lastDragLocation: CGPoint?
    @State private var swipeAccumulated: CGSize = .zero
    @State private var activeTouchPoint: CGPoint?

    var body: some View {
        Group {
            if mode == .dpad {
                circularDPad
            } else {
                touchpadSurface
            }
        }
        .frame(height: 262)
        .animation(.easeInOut(duration: 0.2), value: mode)
    }

    // MARK: - Circular Tactile D-Pad

    private var circularDPad: some View {
        ZStack {
            // Outer anodized ring
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.135, green: 0.147, blue: 0.178),
                            Color(red: 0.095, green: 0.103, blue: 0.125)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 262, height: 262)
                .overlay(
                    Circle()
                        .stroke(RemoteTheme.rimGradient, lineWidth: 1.2)
                )
                .shadow(color: .black.opacity(0.55), radius: 14, x: 0, y: 8)

            // Directional buttons
            VStack(spacing: 0) {
                directionButton(symbol: "chevron.up", key: .up)
                    .frame(width: 88, height: 60)
                Spacer()
                directionButton(symbol: "chevron.down", key: .down)
                    .frame(width: 88, height: 60)
            }
            .frame(height: 252)

            HStack(spacing: 0) {
                directionButton(symbol: "chevron.left", key: .left)
                    .frame(width: 60, height: 88)
                Spacer()
                directionButton(symbol: "chevron.right", key: .right)
                    .frame(width: 60, height: 88)
            }
            .frame(width: 252)

            // Center OK button
            Button {
                onKey(.enter)
            } label: {
                Text("OK")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(width: 78, height: 78)
            }
            .buttonStyle(
                TactileButtonStyle(
                    isCircle: true,
                    fillColor: Color(red: 0.165, green: 0.178, blue: 0.212),
                    pressedColor: Color(red: 0.23, green: 0.25, blue: 0.295)
                )
            )
            .accessibilityLabel("Confirmar")
        }
    }

    private func directionButton(symbol: String, key: RemoteKey) -> some View {
        Button {
            onKey(key)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(RemoteTheme.inkPrimary.opacity(0.88))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainDPadPressStyle())
    }

    // MARK: - Smooth Dark Touchpad

    private var touchpadSurface: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.115, green: 0.125, blue: 0.150),
                                Color(red: 0.082, green: 0.088, blue: 0.106)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(RemoteTheme.rimGradient, lineWidth: 1.2)
                    )
                    .shadow(color: .black.opacity(0.5), radius: 12, x: 0, y: 6)

                // Subtle tactile dot-grid texture
                Canvas { context, size in
                    let spacing: CGFloat = 18
                    let cols = Int(size.width / spacing)
                    let rows = Int(size.height / spacing)
                    for r in 1..<rows {
                        for c in 1..<cols {
                            let pt = CGPoint(x: CGFloat(c) * spacing, y: CGFloat(r) * spacing)
                            let rect = CGRect(x: pt.x - 0.75, y: pt.y - 0.75, width: 1.5, height: 1.5)
                            context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.055)))
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .allowsHitTesting(false)

                if let pt = activeTouchPoint {
                    Circle()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 52, height: 52)
                        .position(pt)
                        .allowsHitTesting(false)
                }

                VStack(spacing: 6) {
                    Image(systemName: brand == .lg ? "cursorarrow.motionlines" : "hand.draw")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(RemoteTheme.inkSecondary.opacity(0.55))
                    Text(brand == .lg
                         ? "Deslize para mover o cursor · Toque para clicar"
                         : "Deslize para navegar · Toque para OK")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(RemoteTheme.inkTertiary)
                }
                .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        activeTouchPoint = value.location
                        if brand == .lg {
                            if let prev = lastDragLocation {
                                let dx = Int((value.location.x - prev.x) * 2.2)
                                let dy = Int((value.location.y - prev.y) * 2.2)
                                if dx != 0 || dy != 0 {
                                    onMoveCursor(dx, dy)
                                }
                            }
                            lastDragLocation = value.location
                        } else {
                            if let prev = lastDragLocation {
                                swipeAccumulated.width += value.location.x - prev.x
                                swipeAccumulated.height += value.location.y - prev.y
                                let threshold: CGFloat = 34
                                if abs(swipeAccumulated.width) > abs(swipeAccumulated.height) {
                                    if swipeAccumulated.width > threshold {
                                        onKey(.right)
                                        swipeAccumulated = .zero
                                    } else if swipeAccumulated.width < -threshold {
                                        onKey(.left)
                                        swipeAccumulated = .zero
                                    }
                                } else {
                                    if swipeAccumulated.height > threshold {
                                        onKey(.down)
                                        swipeAccumulated = .zero
                                    } else if swipeAccumulated.height < -threshold {
                                        onKey(.up)
                                        swipeAccumulated = .zero
                                    }
                                }
                            }
                            lastDragLocation = value.location
                        }
                    }
                    .onEnded { value in
                        let dist = hypot(value.translation.width, value.translation.height)
                        if dist < 10 {
                            onClickCursor()
                        }
                        lastDragLocation = nil
                        swipeAccumulated = .zero
                        activeTouchPoint = nil
                    }
            )
        }
    }
}

private struct PlainDPadPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1.0)
            .opacity(configuration.isPressed ? 0.55 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
