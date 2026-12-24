import SwiftUI

/// Renders the exact Medium widget, Large widget, and Lock Screen Live Activity banner at real iOS dimensions
/// for visual verification (--demo-widget-preview).
struct WidgetPreviewView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                sectionLabel("WIDGET MÉDIO · TELA DE INÍCIO")
                MediumRemoteWidgetView(snapshot: .preview)
                    .frame(width: 360, height: 169)
                    .background(WidgetPalette.canvasGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.6), radius: 16, y: 8)

                sectionLabel("WIDGET GRANDE · TELA DE INÍCIO")
                LargeRemoteWidgetView(snapshot: .preview)
                    .frame(width: 360, height: 379)
                    .background(WidgetPalette.canvasGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.6), radius: 16, y: 8)

                sectionLabel("TELA BLOQUEADA · ATIVIDADE AO VIVO")
                LockScreenActivityBannerView(
                    tvName: "Sala",
                    transportLabel: "Wi-Fi",
                    lastAction: nil
                )
                .frame(width: 360)
                .background(WidgetPalette.canvasGradient)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.6)
                )
                .shadow(color: .black.opacity(0.6), radius: 16, y: 8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .background(
            LinearGradient(
                colors: [RemoteTheme.rgb(0x16161D), RemoteTheme.rgb(0x07070A)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.1)
            .foregroundStyle(Color.white.opacity(0.45))
    }
}
