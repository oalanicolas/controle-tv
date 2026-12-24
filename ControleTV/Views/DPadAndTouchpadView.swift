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
            let ringDiameter = min(176, size.height - 34)
            ZStack {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(RemoteTheme.vertical(RemoteTheme.padRecessTop, RemoteTheme.padRecessBottom))
                    .overlay(
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .stroke(RemoteTheme.specularRim, lineWidth: 0.6)
                    )
                    .overlay(
                        // Inner top shade: recessed surface
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .stroke(Color.black.opacity(0.55), lineWidth: 1.2)
                            .blur(radius: 1.2)
                            .mask(
                                LinearGradient(colors: [Color.black, Color.clear], startPoint: .top, endPoint: .center)
                            )
                    )

                clickRing(diameter: ringDiameter)

                // Touch glow
                if let pt = touchPoint {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.14), Color.white.opacity(0.0)],
                                center: .center,
                                startRadius: 0,
                                endRadius: 64
                            )
                        )
                        .frame(width: 128, height: 128)
                        .position(pt)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                if brand == .lg {
                    cursorToggle
                        .position(x: size.width - 50, y: size.height - 24)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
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

    /// Siri Remote style circular click ring with chevrons and a center OK disc.
    private func clickRing(diameter: CGFloat) -> some View {
        let okDiameter = diameter * 0.39
        let chevronOffset = (diameter / 2 + okDiameter / 2) / 2
        return ZStack {
            Circle()
                .fill(RemoteTheme.vertical(RemoteTheme.ringTop, RemoteTheme.ringBottom))
                .overlay(Circle().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
                .shadow(color: Color.black.opacity(0.5), radius: 10, y: 5)
                .frame(width: diameter, height: diameter)

            chevron("chevron.up", .up).offset(y: -chevronOffset)
            chevron("chevron.down", .down).offset(y: chevronOffset)
            chevron("chevron.left", .left).offset(x: -chevronOffset)
            chevron("chevron.right", .right).offset(x: chevronOffset)

            Circle()
                .fill(
                    RemoteTheme.vertical(
                        highlight == .enter ? RemoteTheme.keyPressedTop : RemoteTheme.okTop,
                        highlight == .enter ? RemoteTheme.keyPressedBottom : RemoteTheme.okBottom
                    )
                )
                .overlay(Circle().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
                .overlay(
                    Circle()
                        .stroke(Color.black.opacity(0.35), lineWidth: 0.5)
                        .padding(-1.5)
                )
                .shadow(color: Color.black.opacity(0.45), radius: 6, y: 3)
                .overlay(
                    Text("OK")
                        .font(.system(size: 13, weight: .medium))
                        .tracking(0.4)
                        .foregroundStyle(Color.white.opacity(highlight == .enter ? 0.85 : 0.48))
                )
                .frame(width: okDiameter, height: okDiameter)
                .scaleEffect(highlight == .enter ? 0.95 : 1.0)
        }
        .allowsHitTesting(false)
    }

    private func chevron(_ symbol: String, _ key: RemoteKey) -> some View {
        let active = highlight == key
        return Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.white.opacity(active ? 0.95 : 0.38))
            .frame(width: 34, height: 34)
            .background(
                Circle()
                    .fill(Color.white.opacity(active ? 0.08 : 0))
            )
            .scaleEffect(active ? 1.15 : 1.0)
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
