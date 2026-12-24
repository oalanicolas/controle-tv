import WidgetKit
import SwiftUI
import AppIntents
#if canImport(ActivityKit)
import ActivityKit
#endif

@main
struct ControleTVWidgetBundle: WidgetBundle {
    var body: some Widget {
        ControleTVRemoteWidget()
        #if canImport(ActivityKit)
        TVRemoteLiveActivity()
        #endif
        if #available(iOS 18.0, *) {
            TVPowerControl()
            TVPlayPauseControl()
            TVMuteControl()
            TVVolumeUpControl()
            TVVolumeDownControl()
        }
    }
}

// MARK: - Home Screen Widget (Medium + Large)

struct RemoteTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: RemoteWidgetSnapshot
}

struct RemoteTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> RemoteTimelineEntry {
        RemoteTimelineEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (RemoteTimelineEntry) -> Void) {
        let snap = context.isPreview ? .preview : RemoteWidgetSnapshot.current()
        completion(RemoteTimelineEntry(date: Date(), snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RemoteTimelineEntry>) -> Void) {
        let entry = RemoteTimelineEntry(date: Date(), snapshot: .current())
        // Refresh in 30 minutes (or immediately when any interactive intent runs)
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct ControleTVWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RemoteTimelineEntry

    var body: some View {
        Group {
            switch family {
            case .systemLarge:
                LargeRemoteWidgetView(snapshot: entry.snapshot)
            default:
                MediumRemoteWidgetView(snapshot: entry.snapshot)
            }
        }
        .containerBackground(for: .widget) {
            WidgetPalette.canvasGradient
        }
    }
}

struct ControleTVRemoteWidget: Widget {
    let kind: String = "ControleTVRemoteWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RemoteTimelineProvider()) { entry in
            ControleTVWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Controle TV")
        .description("Controle sua TV Samsung ou LG e abra seus serviços de streaming direto da Tela de Início.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - Lock Screen & Dynamic Island Live Activity

#if canImport(ActivityKit)
struct TVRemoteLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TVRemoteActivityAttributes.self) { context in
            LockScreenActivityBannerView(
                tvName: context.state.tvName,
                transportLabel: context.state.transportLabel,
                lastAction: context.state.lastAction
            )
            .activityBackgroundTint(RemoteTheme.obsidian)
            .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(context.state.transportLabel == "Nuvem" ? WidgetPalette.dotBlue : WidgetPalette.dotGreen)
                            .frame(width: 6, height: 6)
                        Text(context.state.tvName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Button(intent: SendTVKeyIntent(key: .power)) {
                        Image(systemName: "power")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(RemoteTheme.powerRed)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(RemoteTheme.keyTop))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        islandKey("minus", key: .volumeDown)
                        islandKey("speaker.slash.fill", key: .mute)
                        islandKey("plus", key: .volumeUp)
                        islandKey("playpause.fill", key: .playPause)
                        islandKey("chevron.backward", key: .back)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: "tv.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
            } compactTrailing: {
                Text(context.state.tvName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineLimit(1)
            } minimal: {
                Image(systemName: "tv.fill")
                    .font(.system(size: 12, weight: .semibold))
            }
        }
    }

    private func islandKey(_ symbol: String, key: RemoteKey) -> some View {
        Button(intent: SendTVKeyIntent(key: key)) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(RemoteTheme.inkPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(RemoteTheme.keyTop)
                )
        }
        .buttonStyle(.plain)
    }
}
#endif
