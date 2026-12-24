import SwiftUI

/// Apple TV Remote style touch & click pad.
/// - Tap near an edge: direction. Tap center: OK.
/// - Swipe: direction (Samsung/LG) — or live pointer on LG when "Cursor" mode is on.
struct AppleTouchPadView: View {
    let brand: TVBrand
    let onKey: (RemoteKey) -> Void
    let onMoveCursor: (Int, Int) -> Void
    let onClickCursor: () -> Void

    @State private var touchPoint: CGPoint?
    @State private var lastDrag: CGPoint?
    @State private var swipeAccum = CGSize.zero
    @State private var swiped = false
    @State private var cursorMode = false
    @State private var highlight: RemoteKey?

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                RoundedRectangle(cornerRadius: 38, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [RemoteTheme.padTop, RemoteTheme.padBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 38, style: .continuous)
                            .stroke(RemoteTheme.rimGradient, lineWidth: 0.5)
                    )

                // Directional markers
                directionalMarkers(size: size)

                // Touch glow
                if let p = touchPoint {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.16), Color.white.opacity(0.0)],
                                center: .center,
                                startRadius: 0,
                                endRadius: 70
                            )
                        )
                        .frame(width: 140, height: 140)
                        .position(p)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if brand == .lg {
                    cursorToggle
                        .position(x: size.width - 52, y: size.height - 28)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if touchPoint == nil {
                            swipeAccum = .zero
                            swiped = false
                        }
                        touchPoint = value.location
                        if cursorMode && brand == .lg {
                            if let prev = lastDrag {
                                let dx = Int((value.location.x - prev.x) * 2.2)
                                let dy = Int((value.location.y - prev.y) * 2.2)
                                if dx != 0 || dy != 0 { onMoveCursor(dx, dy) }
                            }
                            lastDrag = value.location
                        } else if let prev = lastDrag {
                            swipeAccum.width += value.location.x - prev.x
                            swipeAccum.height += value.location.y - prev.y
                            lastDrag = value.location
                            let threshold: CGFloat = 36
                            if abs(swipeAccum.width) > abs(swipeAccum.height) {
                                if swipeAccum.width > threshold { fire(.right); swipeAccum = .zero; swiped = true }
                                else if swipeAccum.width < -threshold { fire(.left); swipeAccum = .zero; swiped = true }
                            } else {
                                if swipeAccum.height > threshold { fire(.down); swipeAccum = .zero; swiped = true }
                                else if swipeAccum.height < -threshold { fire(.up); swipeAccum = .zero; swiped = true }
                            }
                        } else {
                            lastDrag = value.location
                        }
                    }
                    .onEnded { value in
                        let distance = hypot(value.translation.width, value.translation.height)
                        if !swiped && distance < 10 {
                            if cursorMode && brand == .lg {
                                onClickCursor()
                            } else {
                                fire(region(for: value.location, in: size))
                            }
                        }
                        touchPoint = nil
                        lastDrag = nil
                        swipeAccum = .zero
                        swiped = false
                    }
            )
        }
    }

    private func fire(_ key: RemoteKey) {
        onKey(key)
        withAnimation(.easeOut(duration: 0.08)) { highlight = key }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            withAnimation(.easeIn(duration: 0.2)) {
                if highlight == key { highlight = nil }
            }
        }
    }

    /// Divides the pad into four triangular edge zones plus a central OK zone.
    private func region(for point: CGPoint, in size: CGSize) -> RemoteKey {
        let nx = (point.x / max(size.width, 1)) - 0.5
        let ny = (point.y / max(size.height, 1)) - 0.5
        if abs(nx) < 0.17 && abs(ny) < 0.2 { return .enter }
        if abs(nx) > abs(ny) {
            return nx < 0 ? .left : .right
        }
        return ny < 0 ? .up : .down
    }

    private func directionalMarkers(size: CGSize) -> some View {
        let inset: CGFloat = 26
        return ZStack {
            marker(.up).position(x: size.width / 2, y: inset)
            marker(.down).position(x: size.width / 2, y: size.height - inset)
            marker(.left).position(x: inset, y: size.height / 2)
            marker(.right).position(x: size.width - inset, y: size.height / 2)

            // Center OK hint: faint concentric ring + dot
            Circle()
                .stroke(Color.white.opacity(highlight == .enter ? 0.4 : 0.11), lineWidth: 1)
                .frame(width: 64, height: 64)
            Circle()
                .fill(Color.white.opacity(highlight == .enter ? 0.7 : 0.26))
                .frame(width: 6, height: 6)
        }
        .allowsHitTesting(false)
    }

    private func marker(_ key: RemoteKey) -> some View {
        Circle()
            .fill(Color.white.opacity(highlight == key ? 0.9 : 0.30))
            .frame(width: 5, height: 5)
            .scaleEffect(highlight == key ? 1.8 : 1.0)
    }

    private var cursorToggle: some View {
        Button {
            Haptics.selection()
            cursorMode.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: cursorMode ? "cursorarrow" : "hand.draw")
                    .font(.system(size: 10, weight: .semibold))
                Text(cursorMode ? "Cursor" : "Deslize")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Color.white.opacity(cursorMode ? 0.9 : 0.45))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(cursorMode ? 0.14 : 0.06)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Alternar cursor da LG")
    }
}
