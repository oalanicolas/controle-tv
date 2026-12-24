import SwiftUI

struct PairingBannerView: View {
    let state: TVConnectionState
    let onReconnect: () -> Void

    var body: some View {
        switch state {
        case .pairing(let message):
            HStack(spacing: 12) {
                ProgressView()
                    .tint(Color(red: 0.98, green: 0.75, blue: 0.22))
                    .scaleEffect(0.9)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pareando com a TV")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(red: 0.98, green: 0.75, blue: 0.22).opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color(red: 0.98, green: 0.75, blue: 0.22).opacity(0.32), lineWidth: 1)
                    )
            )

        case .failed(let reason):
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RemoteTheme.powerRed)
                Text(reason)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button("Tentar") {
                    Haptics.light()
                    onReconnect()
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RemoteTheme.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(RemoteTheme.keyCapPressed))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(RemoteTheme.powerRed.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(RemoteTheme.powerRed.opacity(0.32), lineWidth: 1)
                    )
            )

        default:
            EmptyView()
        }
    }
}
