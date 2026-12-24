import SwiftUI

struct MainRemoteView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @ObservedObject var store: TVStore

    var body: some View {
        GeometryReader { proxy in
            let h = proxy.size.height
            let padHeight = min(245, max(210, h * 0.30))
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

                    coreActions

                    Spacer(minLength: 12)

                    volumeRow

                    Spacer(minLength: 18)

                    streamingGrid(tileHeight: min(80, max(64, h * 0.092)))
                        .padding(.bottom, 8)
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
    // MARK: - Core actions (Voltar · Início · Play/Pause · Entradas)

    private var coreActions: some View {
        HStack {
            circleButton(symbol: "chevron.backward", label: "Voltar") { viewModel.press(.back) }
            Spacer()
            circleButton(symbol: "tv", label: "Início") { viewModel.press(.home) }
            Spacer()
            circleButton(symbol: "playpause.fill", label: "Reproduzir ou pausar", glyphSize: 20) { viewModel.press(.playPause) }
            Spacer()
            circleButton(symbol: "rectangle.on.rectangle", label: "Entradas") { viewModel.press(.source) }
        }
        .padding(.horizontal, 2)
    }

    private func circleButton(symbol: String, label: String, glyphSize: CGFloat = 20, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyphSize, weight: .medium))
                .foregroundStyle(RemoteTheme.inkPrimary)
                .frame(width: 60, height: 60)
        }
        .buttonStyle(AppleButtonStyle(shape: .circle))
        .accessibilityLabel(label)
    }

    // MARK: - Volume row

    private var volumeRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                Button { viewModel.press(.volumeDown) } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PillHalfStyle())
                .accessibilityLabel("Diminuir volume")

                Group {
                    if let vol = viewModel.volumeLevel {
                        Text("\(vol)")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(viewModel.isMuted ? RemoteTheme.powerRed : Color.white.opacity(0.6))
                            .contentTransition(.numericText())
                    } else {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.35))
                    }
                }
                .frame(width: 44, height: 56)
                .allowsHitTesting(false)

                Button { viewModel.press(.volumeUp) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PillHalfStyle())
                .accessibilityLabel("Aumentar volume")
            }
            .frame(height: 56)
            .background(
                Capsule()
                    .fill(RemoteTheme.surface)
                    .overlay(Capsule().stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
            )

            Button {
                viewModel.press(.mute)
            } label: {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(viewModel.isMuted ? Color.black : RemoteTheme.inkPrimary)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(
                AppleButtonStyle(
                    shape: .circle,
                    fill: viewModel.isMuted ? Color.white.opacity(0.92) : RemoteTheme.surface,
                    pressedFill: viewModel.isMuted ? Color.white.opacity(0.75) : RemoteTheme.keyCapPressed
                )
            )
            .accessibilityLabel("Mudo")
        }
    }

    // MARK: - Streaming grid (4 x 2)

    private func streamingGrid(tileHeight: CGFloat) -> some View {
        let apps = StreamingApp.defaults
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(apps) { app in
                Button {
                    viewModel.launchStreaming(app)
                } label: {
                    Image(app.logoAssetName)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: tileHeight, height: tileHeight)
                        .frame(maxWidth: .infinity)
                        .frame(height: tileHeight)
                }
                .buttonStyle(AppleButtonStyle(shape: .rounded(18)))
                .accessibilityLabel(app.name)
            }
        }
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
