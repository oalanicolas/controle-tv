import SwiftUI

struct CloudAccountsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject var viewModel: RemoteViewModel
    @ObservedObject var cloud: CloudAccounts
    @ObservedObject var store: TVStore

    @State private var smartThingsPAT = ""
    @State private var lgPAT = ""
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var redirectURI = ""
    @State private var showLogin = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header

                    providerCard(
                        title: "Samsung SmartThings",
                        subtitle: "TVs Samsung pela nuvem, de qualquer rede ou 5G",
                        brand: .samsung,
                        connected: cloud.smartThingsConnected,
                        linkedCount: store.cloudLinkedCount(provider: .smartThings),
                        message: cloud.smartThingsMessage,
                        busy: cloud.isBusySmartThings,
                        pat: $smartThingsPAT,
                        tokenURL: URL(string: "https://account.smartthings.com/tokens")!,
                        tokenButtonTitle: "Gerar token na Samsung",
                        onConnect: {
                            let pat = smartThingsPAT
                            Task {
                                await cloud.connectSmartThings(pat: pat, store: store)
                                smartThingsPAT = ""
                                viewModel.refreshTransport()
                            }
                        },
                        onDisconnect: {
                            cloud.disconnectSmartThings(store: store)
                            viewModel.refreshTransport()
                        }
                    )

                    if !cloud.smartThingsConnected { lastingLoginCard }

                    providerCard(
                        title: "LG ThinQ",
                        subtitle: "Conta LG ThinQ Connect",
                        brand: .lg,
                        connected: cloud.lgThinQConnected,
                        linkedCount: store.cloudLinkedCount(provider: .lgThinQ),
                        message: cloud.lgThinQMessage,
                        busy: cloud.isBusyLG,
                        pat: $lgPAT,
                        tokenURL: URL(string: "https://connect-pat.lgthinq.com")!,
                        tokenButtonTitle: "Gerar token na LG ThinQ",
                        onConnect: {
                            let pat = lgPAT
                            Task {
                                await cloud.connectLGThinQ(pat: pat, store: store)
                                lgPAT = ""
                                viewModel.refreshTransport()
                            }
                        },
                        onDisconnect: {
                            cloud.disconnectLGThinQ(store: store)
                            viewModel.refreshTransport()
                        }
                    )

                    Text("Os tokens ficam guardados apenas no Chaveiro do iPhone. Comandos que a nuvem não oferece continuam disponíveis pelo Wi-Fi local.")
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .background(RemoteTheme.background)
            .navigationTitle("Contas na Nuvem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showLogin) {
            SmartThingsLoginSheet(app: oauthApp) { result in
                let app = oauthApp
                Task {
                    await cloud.signInSmartThings(app: app, result: result, store: store)
                    if cloud.smartThingsConnected { clientSecret = "" }
                    viewModel.refreshTransport()
                }
            }
        }
    }

    private var oauthApp: SmartThingsOAuthApp {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return SmartThingsOAuthApp(clientID: clean(clientID), clientSecret: clean(clientSecret), redirectURI: clean(redirectURI))
    }

    /// Samsung only gives lasting access to an app registered by the user in its developer console.
    private var lastingLoginCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("SmartThings · login permanente")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(RemoteTheme.inkPrimary)
            Text("Registre um API Access App no console da Samsung com as permissões r:devices:* e x:devices:* e um endereço de retorno https de um domínio seu. O app renova o acesso sozinho.")
                .font(.system(size: 12))
                .foregroundStyle(RemoteTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            oauthField { TextField("Client ID", text: $clientID) }
            oauthField { SecureField("Client Secret", text: $clientSecret) }
            oauthField { TextField("Endereço de retorno (https://...)", text: $redirectURI).keyboardType(.URL) }

            HStack(spacing: 10) {
                Button {
                    Haptics.light()
                    if let url = URL(string: "https://developer.smartthings.com/docs/service-integrations/app-setup") { openURL(url) }
                } label: {
                    Label("Como registrar", systemImage: "safari")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 13, fillColor: RemoteTheme.surface))

                Button {
                    Haptics.medium()
                    showLogin = true
                } label: {
                    Text("Entrar na Samsung")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 13, fillColor: RemoteTheme.keyCapPressed))
                .disabled(!oauthApp.isValid || cloud.isBusySmartThings)
                .opacity(oauthApp.isValid ? 1 : 0.5)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(RemoteTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(RemoteTheme.subtleRim, lineWidth: 1))
        )
    }

    private func oauthField<Field: View>(@ViewBuilder _ field: () -> Field) -> some View {
        field()
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.system(size: 14, design: .monospaced))
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RemoteTheme.background)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(RemoteTheme.subtleRim, lineWidth: 1))
            )
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(RemoteTheme.keyCap).frame(width: 44, height: 44)
                Image(systemName: "cloud.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Controle fora do Wi-Fi")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                Text("Conecte suas contas para usar o controle no 5G ou em outra rede.")
                    .font(.system(size: 12))
                    .foregroundStyle(RemoteTheme.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(RemoteTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(RemoteTheme.subtleRim, lineWidth: 1))
        )
    }

    private func providerCard(
        title: String,
        subtitle: String,
        brand: TVBrand,
        connected: Bool,
        linkedCount: Int,
        message: String?,
        busy: Bool,
        pat: Binding<String>,
        tokenURL: URL,
        tokenButtonTitle: String,
        onConnect: @escaping () -> Void,
        onDisconnect: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(brand.accentColor.opacity(0.16))
                        .frame(width: 40, height: 40)
                    Image(systemName: brand.iconName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(brand.accentColor)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                }
                Spacer(minLength: 4)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(connected ? Color(red: 0.22, green: 0.84, blue: 0.48) : Color(white: 0.4))
                    .frame(width: 7, height: 7)
                Text(connected ? "Conectado · \(linkedCount) TV(s)" : "Não conectado")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(connected ? Color(red: 0.22, green: 0.84, blue: 0.48) : RemoteTheme.inkSecondary)
            }

            if !connected {
                SecureField(brand == .samsung ? "Cole aqui o token (vale 24 horas)" : "Cole aqui o token (PAT)", text: pat)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 14, design: .monospaced))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(RemoteTheme.background)
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(RemoteTheme.subtleRim, lineWidth: 1))
                    )

                HStack(spacing: 10) {
                    Button {
                        Haptics.light()
                        openURL(tokenURL)
                    } label: {
                        Label(tokenButtonTitle, systemImage: "safari")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(.horizontal, 6)
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 13, fillColor: RemoteTheme.surface))

                    Button {
                        Haptics.medium()
                        onConnect()
                    } label: {
                        HStack(spacing: 6) {
                            if busy { ProgressView().tint(RemoteTheme.inkPrimary).scaleEffect(0.8) }
                            Text("Conectar e buscar TVs")
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 13, fillColor: RemoteTheme.keyCapPressed))
                    .disabled(busy)
                }
            } else {
                Button(role: .destructive) {
                    Haptics.light()
                    onDisconnect()
                } label: {
                    Text("Desconectar")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RemoteTheme.powerRed)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 13, fillColor: RemoteTheme.powerRed.opacity(0.10), borderColor: RemoteTheme.powerRed.opacity(0.25)))
            }

            if let message {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(RemoteTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(RemoteTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(RemoteTheme.subtleRim, lineWidth: 1))
        )
    }
}

struct TransportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: RemoteViewModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                option(.automatic, title: "Automático", detail: "Usa o Wi-Fi local quando disponível e a nuvem quando não estiver.")
                option(.localWiFi, title: "Wi-Fi local", detail: "Sempre pelo Wi-Fi da casa. Mais rápido e com todos os botões.")
                option(.cloud, title: "Nuvem", detail: "Pela internet, via SmartThings ou LG ThinQ.")
                Spacer()
            }
            .padding(18)
            .background(RemoteTheme.background)
            .navigationTitle("Conexão")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .presentationDetents([.fraction(0.48)])
        .preferredColorScheme(.dark)
    }

    private func option(_ pref: TransportPreference, title: String, detail: String) -> some View {
        let selected = viewModel.transportPreference == pref
        let disabled = (pref == .cloud && !viewModel.cloudAvailableForActiveTV)
            || (pref == .localWiFi && !(viewModel.activeTV?.hasLocalAddress ?? false))
        return Button {
            Haptics.selection()
            viewModel.setTransportPreference(pref)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(red: 0.22, green: 0.84, blue: 0.48))
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(selected ? RemoteTheme.keyCap : RemoteTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(RemoteTheme.subtleRim, lineWidth: 1))
            )
            .opacity(disabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
