import SwiftUI
import AppIntents
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Snapshot rendered by Medium and Large Home Screen widgets (and the in-app widget preview).
struct RemoteWidgetSnapshot: Equatable {
    let tvName: String?
    let brand: TVBrand?
    let transportLabel: String
    let isCloudOnly: Bool
    let hasMultipleTVs: Bool
    let lastAction: String?

    static func current() -> RemoteWidgetSnapshot {
        let defaults = AppGroup.defaults
        var saved: [TVDevice] = []
        var selectedId: UUID?
        if let shared = AppGroup.loadSharedTVState(), !shared.savedTVs.isEmpty {
            saved = shared.savedTVs
            selectedId = shared.selectedTVId
        } else {
            if let data = defaults.data(forKey: TVStore.savedTVsKey),
               let decoded = try? JSONDecoder().decode([TVDevice].self, from: data) {
                saved = decoded
            }
            selectedId = defaults.string(forKey: TVStore.selectedTVKey).flatMap(UUID.init(uuidString:))
        }
        let active = saved.first(where: { $0.id == selectedId }) ?? saved.first
        let isCloudOnly = (active != nil) && !(active?.hasLocalAddress ?? false) && (active?.hasCloudLink ?? false)
        let transport: String = {
            guard let active else { return "Sem TV" }
            if active.hasLocalAddress { return "Wi-Fi" }
            if active.hasCloudLink { return "Nuvem" }
            return "Offline"
        }()
        return RemoteWidgetSnapshot(
            tvName: active?.name,
            brand: active?.brand,
            transportLabel: transport,
            isCloudOnly: isCloudOnly,
            hasMultipleTVs: saved.count > 1,
            lastAction: AppGroup.recentWidgetAction(maxAge: 5, defaults: defaults)
        )
    }

    static let preview = RemoteWidgetSnapshot(
        tvName: "Sala",
        brand: .samsung,
        transportLabel: "Wi-Fi",
        isCloudOnly: false,
        hasMultipleTVs: true,
        lastAction: nil
    )
}

// MARK: - Shared Widget Styling

enum WidgetPalette {
    static let bgTop = RemoteTheme.rgb(0x111116)
    static let bgBottom = RemoteTheme.rgb(0x050507)
    static let dotGreen = Color(red: 0.22, green: 0.84, blue: 0.48)
    static let dotBlue = Color(red: 0.28, green: 0.62, blue: 1.0)

    static var canvasGradient: LinearGradient {
        LinearGradient(colors: [bgTop, bgBottom], startPoint: .top, endPoint: .bottom)
    }
}

private struct WidgetKeyBackground: View {
    var cornerRadius: CGFloat? = nil // nil = Circle, .infinity = Capsule
    var isTile: Bool = false

    var body: some View {
        let top = isTile ? RemoteTheme.tileTop : RemoteTheme.keyTop
        let bottom = isTile ? RemoteTheme.tileBottom : RemoteTheme.keyBottom
        if let r = cornerRadius {
            if r.isInfinite {
                Capsule()
                    .fill(RemoteTheme.vertical(top, bottom))
                    .overlay(Capsule().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
            } else {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(RemoteTheme.vertical(top, bottom))
                    .overlay(
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .stroke(RemoteTheme.specularRim, lineWidth: 0.6)
                    )
            }
        } else {
            Circle()
                .fill(RemoteTheme.vertical(top, bottom))
                .overlay(Circle().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
        }
    }
}

// MARK: - Empty State

struct WidgetEmptyStateView: View {
    var compact: Bool = false

    var body: some View {
        Link(destination: URL(string: "controletv://open")!) {
            VStack(spacing: compact ? 6 : 10) {
                Image(systemName: "tv")
                    .font(.system(size: compact ? 22 : 28, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkSecondary)
                Text("Adicionar TV no Controle TV")
                    .font(.system(size: compact ? 13 : 15, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .multilineTextAlignment(.center)
                Text("Toque para configurar Samsung ou LG")
                    .font(.system(size: 11))
                    .foregroundStyle(RemoteTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Medium Widget ("Controle Rápido")

struct MediumRemoteWidgetView: View {
    let snapshot: RemoteWidgetSnapshot

    private var quickApps: [(app: StreamingApp, shortName: String)] {
        let list = Array(StreamingApp.defaults.prefix(4))
        return list.map { app in
            let short = app.id == "prime" ? "Prime" : app.name
            return (app, short)
        }
    }

    var body: some View {
        if let tvName = snapshot.tvName {
            VStack(spacing: 10) {
                // Top bar: TV switcher + Power
                HStack(spacing: 8) {
                    Button(intent: CycleActiveTVIntent()) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(snapshot.isCloudOnly ? WidgetPalette.dotBlue : WidgetPalette.dotGreen)
                                .frame(width: 6, height: 6)
                            Text(tvName)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RemoteTheme.inkPrimary)
                                .lineLimit(1)
                            if snapshot.hasMultipleTVs {
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(RemoteTheme.inkSecondary)
                            }
                            Text("· \(snapshot.lastAction ?? snapshot.transportLabel)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(RemoteTheme.inkSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(WidgetKeyBackground(cornerRadius: .infinity, isTile: true))
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    Button(intent: SendTVKeyIntent(key: .power)) {
                        Image(systemName: "power")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(RemoteTheme.powerRed)
                            .frame(width: 30, height: 30)
                            .background(WidgetKeyBackground())
                    }
                    .buttonStyle(.plain)
                }

                // Middle row: Volume pill + Mute + Play/Pause + Back + Home
                HStack(spacing: 7) {
                    HStack(spacing: 0) {
                        Button(intent: SendTVKeyIntent(key: .volumeDown)) {
                            Image(systemName: "minus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RemoteTheme.inkPrimary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.plain)

                        Text("Vol")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkSecondary)
                            .frame(width: 24)

                        Button(intent: SendTVKeyIntent(key: .volumeUp)) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RemoteTheme.inkPrimary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(height: 40)
                    .background(WidgetKeyBackground(cornerRadius: .infinity))

                    mediumCircle("speaker.slash.fill", key: .mute)
                    mediumCircle("playpause.fill", key: .playPause)
                    mediumCircle("chevron.backward", key: .back)
                    mediumCircle("tv", key: .home)
                }

                // Bottom row: 4 quick streaming services
                HStack(spacing: 7) {
                    ForEach(quickApps, id: \.app.id) { item in
                        Button(intent: LaunchTVAppIntent(app: item.app)) {
                            HStack(spacing: 5) {
                                Image(item.app.iconAssetName)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 20, height: 20)
                                Text(item.shortName)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .padding(.horizontal, 7)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(WidgetKeyBackground(cornerRadius: 11, isTile: true))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
        } else {
            WidgetEmptyStateView(compact: true)
                .padding(14)
        }
    }

    private func mediumCircle(_ symbol: String, key: RemoteKey) -> some View {
        Button(intent: SendTVKeyIntent(key: key)) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(RemoteTheme.inkPrimary)
                .frame(width: 38, height: 38)
                .background(WidgetKeyBackground())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Large Widget ("Controle Completo")

struct LargeRemoteWidgetView: View {
    let snapshot: RemoteWidgetSnapshot

    private let appColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

    var body: some View {
        if let tvName = snapshot.tvName {
            VStack(spacing: 12) {
                // Top bar: Power · TV Switcher · Open App
                ZStack {
                    Button(intent: CycleActiveTVIntent()) {
                        VStack(spacing: 1) {
                            HStack(spacing: 4) {
                                Text(tvName)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(RemoteTheme.inkPrimary)
                                    .lineLimit(1)
                                if snapshot.hasMultipleTVs {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(RemoteTheme.inkSecondary)
                                }
                            }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(snapshot.isCloudOnly ? WidgetPalette.dotBlue : WidgetPalette.dotGreen)
                                    .frame(width: 5, height: 5)
                                Text(snapshot.lastAction ?? snapshot.transportLabel)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(RemoteTheme.inkSecondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    HStack {
                        Button(intent: SendTVKeyIntent(key: .power)) {
                            Image(systemName: "power")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(RemoteTheme.powerRed)
                                .frame(width: 32, height: 32)
                                .background(WidgetKeyBackground())
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Link(destination: URL(string: "controletv://open")!) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(RemoteTheme.inkSecondary)
                                .frame(width: 32, height: 32)
                                .background(WidgetKeyBackground())
                        }
                    }
                }
                .frame(height: 32)

                // Upper section: Siri Remote circular D-Pad (left) + Volume pill & action buttons (right)
                HStack(spacing: 12) {
                    compactDPad

                    // Vertical Volume + Mute pill
                    VStack(spacing: 0) {
                        Button(intent: SendTVKeyIntent(key: .volumeUp)) {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(RemoteTheme.inkPrimary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.plain)

                        Button(intent: SendTVKeyIntent(key: .mute)) {
                            Image(systemName: "speaker.slash.fill")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(RemoteTheme.inkSecondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.plain)

                        Button(intent: SendTVKeyIntent(key: .volumeDown)) {
                            Image(systemName: "minus")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(RemoteTheme.inkPrimary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(width: 50, height: 140)
                    .background(WidgetKeyBackground(cornerRadius: .infinity))

                    // Stacked action pills: Voltar, Início, Play/Pause
                    VStack(spacing: 7) {
                        largeActionPill("chevron.backward", label: "Voltar", key: .back)
                        largeActionPill("tv", label: "Início", key: .home)
                        largeActionPill("playpause.fill", label: "Play", key: .playPause)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 140)
                }

                // Bottom section: 2x3 horizontal streaming cards (matching v1.4)
                LazyVGrid(columns: appColumns, spacing: 8) {
                    ForEach(StreamingApp.defaults) { app in
                        Button(intent: LaunchTVAppIntent(app: app)) {
                            HStack(spacing: 9) {
                                Image(app.iconAssetName)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 26, height: 26)
                                Text(app.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(WidgetKeyBackground(cornerRadius: 13, isTile: true))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
        } else {
            WidgetEmptyStateView(compact: false)
                .padding(14)
        }
    }

    private var compactDPad: some View {
        let ring: CGFloat = 140
        let ok: CGFloat = 52
        let offset: CGFloat = (ring / 2 + ok / 2) / 2

        return ZStack {
            Circle()
                .fill(RemoteTheme.vertical(RemoteTheme.ringTop, RemoteTheme.ringBottom))
                .overlay(Circle().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
                .frame(width: ring, height: ring)

            dpadButton("chevron.up", key: .up).offset(y: -offset)
            dpadButton("chevron.down", key: .down).offset(y: offset)
            dpadButton("chevron.left", key: .left).offset(x: -offset)
            dpadButton("chevron.right", key: .right).offset(x: offset)

            Button(intent: SendTVKeyIntent(key: .enter)) {
                Text("OK")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .frame(width: ok, height: ok)
                    .background(
                        Circle()
                            .fill(RemoteTheme.vertical(RemoteTheme.okTop, RemoteTheme.okBottom))
                            .overlay(Circle().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
                    )
            }
            .buttonStyle(.plain)
        }
        .frame(width: ring, height: ring)
    }

    private func dpadButton(_ symbol: String, key: RemoteKey) -> some View {
        Button(intent: SendTVKeyIntent(key: key)) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.45))
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func largeActionPill(_ symbol: String, label: String, key: RemoteKey) -> some View {
        Button(intent: SendTVKeyIntent(key: key)) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(width: 18)
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WidgetKeyBackground(cornerRadius: 13, isTile: true))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Lock Screen Live Activity Banner

struct LockScreenActivityBannerView: View {
    let tvName: String
    let transportLabel: String
    let lastAction: String?

    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(transportLabel == "Nuvem" ? WidgetPalette.dotBlue : WidgetPalette.dotGreen)
                        .frame(width: 6, height: 6)
                    Text(tvName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .lineLimit(1)
                    Text("· \(lastAction ?? transportLabel)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                        .lineLimit(1)
                }

                Spacer()

                Button(intent: SendTVKeyIntent(key: .power)) {
                    Image(systemName: "power")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RemoteTheme.powerRed)
                        .frame(width: 30, height: 30)
                        .background(WidgetKeyBackground())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                lockKey("minus", key: .volumeDown)
                lockKey("speaker.slash.fill", key: .mute)
                lockKey("plus", key: .volumeUp)
                lockKey("playpause.fill", key: .playPause)
                lockKey("chevron.backward", key: .back)
                lockKey("tv", key: .home)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func lockKey(_ symbol: String, key: RemoteKey) -> some View {
        Button(intent: SendTVKeyIntent(key: key)) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(RemoteTheme.inkPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(WidgetKeyBackground(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
