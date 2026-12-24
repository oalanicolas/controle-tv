import SwiftUI

struct MainRemoteView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @ObservedObject var store: TVStore

    var body: some View {
        GeometryReader { proxy in
            let h = proxy.size.height
            let padHeight = min(300, max(220, h * 0.33))
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    topHeader
                        .padding(.top, 4)

                    if showsBanner {
                        PairingBannerView(
                            state: viewModel.connectionState,
                            onReconnect: { viewModel.reconnect() }
                        )
                        .padding(.top, 10)
                    }

                    Spacer(minLength: 12)

                    AppleTouchPadView(
                        brand: viewModel.activeTV?.brand ?? .samsung,
                        onKey: { viewModel.press($0) },
                        onMoveCursor: { dx, dy in viewModel.moveTouchpad(dx: dx, dy: dy) },
                        onClickCursor: { viewModel.clickTouchpad() }
                    )
                    .frame(height: padHeight)

                    Spacer(minLength: 16)

                    primaryButtons

                    Spacer(minLength: 16)

                    lowerCluster

                    Spacer(minLength: 16)

                    appsBar
                        .padding(.bottom, 6)
                }
                .padding(.horizontal, 24)

                if let toast = viewModel.toastMessage {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(
                                Capsule()
                                    .fill(Color(white: 0.17))
                                    .overlay(Capsule().stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
                            )
                            .padding(.bottom, 64)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
        }
        .sheet(isPresented: $viewModel.showDiscoverySheet) {
            TVDiscoverySheet(
                viewModel: viewModel,
                discovery: viewModel.discovery,
                store: store
            )
        }
        .sheet(isPresented: $viewModel.showKeyboardSheet) {
            KeyboardSheet(
                tvName: viewModel.activeTV?.name ?? "sua TV",
                onSendText: { viewModel.sendText($0) },
                onEnter: { viewModel.sendTextEnter() },
                onBackspace: { viewModel.sendTextBackspace() }
            )
        }
        .sheet(isPresented: $viewModel.showNumberPadSheet) {
            NumberPadSheet { viewModel.press($0) }
        }
        .sheet(isPresented: $viewModel.showTransportSheet) {
            TransportSheet(viewModel: viewModel)
        }
        .alert(
            "Certificado da TV mudou",
            isPresented: Binding(
                get: { viewModel.certificateAlertHost != nil },
                set: { if !$0 { viewModel.certificateAlertHost = nil } }
            )
        ) {
            Button("Confiar novamente") { viewModel.retrustCertificate() }
            Button("Cancelar", role: .cancel) { viewModel.certificateAlertHost = nil }
        } message: {
            Text("O certificado de segurança da TV em \(viewModel.certificateAlertHost ?? "") é diferente do registrado na primeira conexão. Se você trocou ou resetou a TV, toque em Confiar novamente.")
        }
        .sheet(isPresented: $viewModel.showInputPickerSheet) {
            InputPickerSheet(inputs: viewModel.externalInputs) { input in
                viewModel.switchInput(input)
            }
        }
    }

    private var showsBanner: Bool {
        switch viewModel.connectionState {
        case .pairing, .failed: return true
        default: return false
        }
    }

    // MARK: - Header

    private var topHeader: some View {
        ZStack {
            VStack(spacing: 2) {
                Button {
                    Haptics.light()
                    viewModel.showDiscoverySheet = true
                } label: {
                    HStack(spacing: 5) {
                        Text(viewModel.activeTV?.name ?? "Selecionar TV")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if viewModel.activeTV != nil {
                    Button {
                        Haptics.light()
                        viewModel.showTransportSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(viewModel.connectionState.dotColor)
                                .frame(width: 6, height: 6)
                            Text(statusLine)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(RemoteTheme.inkSecondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tipo de conexão")
                }
            }
            .padding(.horizontal, 56)

            HStack {
                Button {
                    viewModel.press(.power)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(RemoteTheme.powerRed)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(AppleButtonStyle(shape: .circle))
                .accessibilityLabel("Ligar ou desligar")

                Spacer()

                Button {
                    Haptics.light()
                    viewModel.showKeyboardSheet = true
                } label: {
                    Image(systemName: "keyboard")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(AppleButtonStyle(shape: .circle))
                .accessibilityLabel("Teclado")
            }
        }
        .frame(height: 48)
    }

    private var statusLine: String {
        switch viewModel.connectionState {
        case .connected:
            return viewModel.activeTransport.label
        case .connecting:
            return "Conectando…"
        case .pairing:
            return "Aguardando TV"
        case .failed:
            return viewModel.activeTransport == .cloud ? "Nuvem" : "Sem conexão"
        case .disconnected:
            return "Desconectada"
        }
    }

    // MARK: - Primary buttons (3 columns x 2 rows)

    private var primaryButtons: some View {
        VStack(spacing: 16) {
            HStack {
                circleButton(symbol: "chevron.backward", label: "Voltar") { viewModel.press(.back) }
                Spacer()
                circleButton(symbol: "tv", label: "Início") { viewModel.press(.home) }
                Spacer()
                circleButton(symbol: "rectangle.on.rectangle", label: "Entradas") { viewModel.press(.source) }
            }
            HStack {
                circleButton(symbol: "backward.fill", label: "Retroceder", glyphSize: 19) { viewModel.press(.rewind) }
                Spacer()
                circleButton(symbol: "playpause.fill", label: "Reproduzir ou pausar", glyphSize: 21) { viewModel.press(.playPause) }
                Spacer()
                circleButton(symbol: "forward.fill", label: "Avançar", glyphSize: 19) { viewModel.press(.fastForward) }
            }
        }
        .padding(.horizontal, 6)
    }

    private func circleButton(symbol: String, label: String, glyphSize: CGFloat = 21, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(RemoteTheme.inkPrimary)
                .frame(width: 62, height: 62)
        }
        .buttonStyle(AppleButtonStyle(shape: .circle))
        .accessibilityLabel(label)
    }

    // MARK: - Lower cluster

    private var lowerCluster: some View {
        HStack {
            volumePill

            Spacer()

            VStack(spacing: 16) {
                Button {
                    viewModel.press(.mute)
                } label: {
                    Image(systemName: viewModel.isMuted ? "speaker.slash.fill" : "speaker.slash")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(viewModel.isMuted ? Color.black : RemoteTheme.inkPrimary)
                        .frame(width: 58, height: 58)
                }
                .buttonStyle(
                    AppleButtonStyle(
                        shape: .circle,
                        fill: viewModel.isMuted ? Color.white.opacity(0.92) : RemoteTheme.surface,
                        pressedFill: viewModel.isMuted ? Color.white.opacity(0.75) : RemoteTheme.keyCapPressed
                    )
                )
                .accessibilityLabel("Mudo")

                Button {
                    Haptics.light()
                    viewModel.showNumberPadSheet = true
                } label: {
                    Text("123")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(width: 58, height: 58)
                }
                .buttonStyle(AppleButtonStyle(shape: .circle))
                .accessibilityLabel("Teclado numérico")
            }

            Spacer()

            channelPill
        }
        .padding(.horizontal, 4)
    }

    private var volumePill: some View {
        VStack(spacing: 0) {
            Button { viewModel.press(.volumeUp) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PillHalfStyle())
            .accessibilityLabel("Aumentar volume")

            Group {
                if let vol = viewModel.volumeLevel {
                    Text("\(vol)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(viewModel.isMuted ? RemoteTheme.powerRed : Color.white.opacity(0.55))
                        .contentTransition(.numericText())
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 22, height: 0.5)
                }
            }
            .frame(height: 18)
            .allowsHitTesting(false)

            Button { viewModel.press(.volumeDown) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PillHalfStyle())
            .accessibilityLabel("Diminuir volume")
        }
        .frame(width: 64, height: 132)
        .background(
            Capsule()
                .fill(RemoteTheme.surface)
                .overlay(Capsule().stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
        )
    }

    private var channelPill: some View {
        VStack(spacing: 0) {
            Button { viewModel.press(.channelUp) } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PillHalfStyle())
            .accessibilityLabel("Próximo canal")

            Text("CH")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(Color.white.opacity(0.35))
                .frame(height: 18)
                .allowsHitTesting(false)

            Button { viewModel.press(.channelDown) } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PillHalfStyle())
            .accessibilityLabel("Canal anterior")
        }
        .frame(width: 64, height: 132)
        .background(
            Capsule()
                .fill(RemoteTheme.surface)
                .overlay(Capsule().stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
        )
    }

    // MARK: - Apps

    private var appsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !viewModel.installedApps.isEmpty {
                    ForEach(viewModel.installedApps) { app in
                        appChip(
                            name: app.name,
                            tint: StreamingApp.defaults.first(where: { $0.name.lowercased() == app.name.lowercased() })?.tintColor
                                ?? Color.white.opacity(0.35)
                        ) { viewModel.launchInstalledApp(app) }
                    }
                } else {
                    ForEach(StreamingApp.defaults) { app in
                        appChip(name: app.name, tint: app.tintColor) { viewModel.launchApp(app) }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 2)
        }
        .padding(.horizontal, -24)
    }

    private func appChip(name: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .frame(height: 34)
        }
        .buttonStyle(AppleButtonStyle(shape: .capsule, fill: RemoteTheme.chip, pressedFill: RemoteTheme.keyCapPressed))
    }
}

private struct PillHalfStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.white.opacity(0.07) : Color.clear)
            .clipShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.9 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}
