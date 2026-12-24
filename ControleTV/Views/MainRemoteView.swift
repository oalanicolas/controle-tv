import SwiftUI

struct MainRemoteView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @ObservedObject var store: TVStore
    @StateObject private var hardwareVolume = HardwareVolumeInterceptor()
    @Environment(\.scenePhase) private var scenePhase

    private var hardwareVolumeShouldRun: Bool {
        hardwareVolume.isEnabled
            && scenePhase == .active
            && !viewModel.showWidgetPreview
            && !viewModel.showDiscoverySheet
            && !viewModel.showKeyboardSheet
            && !viewModel.showNumberPadSheet
            && !viewModel.showTransportSheet
            && !viewModel.showInputPickerSheet
            && !viewModel.showCloudAccountsSheet
            && store.selectedTV != nil
    }

    private func syncHardwareVolume() {
        let stored = (UserDefaults.standard.object(forKey: HardwareVolumeInterceptor.enabledKey) as? Bool) ?? true
        if hardwareVolume.isEnabled != stored { hardwareVolume.isEnabled = stored }
        if hardwareVolumeShouldRun {
            hardwareVolume.activate()
        } else {
            hardwareVolume.deactivate()
        }
    }

    var body: some View {
        if viewModel.showWidgetPreview {
            WidgetPreviewView()
        } else {
        GeometryReader { proxy in
            let h = proxy.size.height
            let padHeight = min(215, max(190, h * 0.27))
            ZStack {
                ObsidianBackground()

                VStack(spacing: 0) {
                    topHeader
                        .padding(.top, 2)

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

                    streamingGrid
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
        .onAppear {
            hardwareVolume.setHandler { direction in
                switch direction {
                case .up: viewModel.press(.volumeUp)
                case .down: viewModel.press(.volumeDown)
                case .none: break
                }
            }
            syncHardwareVolume()
        }
        .onDisappear { hardwareVolume.deactivate() }
        .onChange(of: scenePhase) { _, phase in
            syncHardwareVolume()
            viewModel.handleScenePhaseActive(phase == .active)
        }
        .onChange(of: hardwareVolume.isEnabled) { _, _ in syncHardwareVolume() }
        .onChange(of: hardwareVolumeShouldRun) { _, _ in syncHardwareVolume() }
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
            .padding(.horizontal, 92)

            HStack {
                Button {
                    viewModel.press(.power)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(RemoteTheme.powerRed)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(AppleButtonStyle(shape: .circle, material: true))
                .accessibilityLabel("Ligar ou desligar")

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        viewModel.toggleLockScreenControl()
                    } label: {
                        Image(systemName: viewModel.isLockScreenActivityActive ? "lock.fill" : "lock")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(viewModel.isLockScreenActivityActive ? Color.black : RemoteTheme.inkPrimary)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(
                        AppleButtonStyle(
                            shape: .circle,
                            fill: viewModel.isLockScreenActivityActive ? Color.white.opacity(0.92) : RemoteTheme.surface,
                            pressedFill: viewModel.isLockScreenActivityActive ? Color.white.opacity(0.75) : RemoteTheme.keyCapPressed,
                            material: !viewModel.isLockScreenActivityActive
                        )
                    )
                    .accessibilityLabel("Fixar na Tela Bloqueada")

                    Button {
                        Haptics.light()
                        viewModel.showKeyboardSheet = true
                    } label: {
                        Image(systemName: "keyboard")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(AppleButtonStyle(shape: .circle, material: true))
                    .accessibilityLabel("Teclado")
                }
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
    // MARK: - Core actions (Voltar · Início · Reproduzir · Entradas)

    private var coreActions: some View {
        HStack(alignment: .top, spacing: 0) {
            circleButton(symbol: "chevron.backward", label: "Voltar") { viewModel.press(.back) }
            Spacer(minLength: 0)
            circleButton(symbol: "tv", label: "Início") { viewModel.press(.home) }
            Spacer(minLength: 0)
            circleButton(symbol: "playpause.fill", label: "Reproduzir", glyphSize: 19) { viewModel.press(.playPause) }
            Spacer(minLength: 0)
            circleButton(symbol: "rectangle.on.rectangle", label: "Entradas") { viewModel.press(.source) }
        }
        .padding(.horizontal, 4)
    }

    private func circleButton(symbol: String, label: String, glyphSize: CGFloat = 19, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: glyphSize, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(width: 54, height: 54)
                    .background(
                        Circle()
                            .fill(RemoteTheme.vertical(RemoteTheme.keyTop, RemoteTheme.keyBottom))
                            .overlay(Circle().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
                            .shadow(color: Color.black.opacity(0.45), radius: 8, y: 4)
                    )
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)
            }
            .frame(width: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(LabeledCirclePressStyle())
        .accessibilityLabel(label == "Reproduzir" ? "Reproduzir ou pausar" : label)
    }

    // MARK: - Volume row

    private var volumeRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                Button { viewModel.press(.volumeDown) } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 19, weight: .medium))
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
                .frame(width: 44, height: 52)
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
            .frame(height: 52)
            .background(
                Capsule()
                    .fill(RemoteTheme.vertical(RemoteTheme.keyTop, RemoteTheme.keyBottom))
                    .overlay(Capsule().stroke(RemoteTheme.specularRim, lineWidth: 0.6))
                    .shadow(color: Color.black.opacity(0.45), radius: 8, y: 4)
            )

            Button {
                viewModel.press(.mute)
            } label: {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(viewModel.isMuted ? Color.black : RemoteTheme.inkPrimary)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(
                AppleButtonStyle(
                    shape: .circle,
                    fill: viewModel.isMuted ? Color.white.opacity(0.92) : RemoteTheme.surface,
                    pressedFill: viewModel.isMuted ? Color.white.opacity(0.75) : RemoteTheme.keyCapPressed,
                    material: !viewModel.isMuted
                )
            )
            .accessibilityLabel("Mudo")
        }
    }

    // MARK: - Streaming grid (2 x 3, icon + name)

    private var streamingGrid: some View {
        let apps = StreamingApp.defaults
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(apps) { app in
                Button {
                    viewModel.launchStreaming(app)
                } label: {
                    HStack(spacing: 11) {
                        Image(app.iconAssetName)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 30, height: 30)
                        Text(app.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.92))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                }
                .buttonStyle(StreamingTileStyle())
                .accessibilityLabel(app.name)
            }
        }
    }
}

/// Horizontal streaming tile: matte dark gradient, top-lit rim, ambient shadow.
private struct StreamingTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        RemoteTheme.vertical(
                            pressed ? RemoteTheme.tilePressedTop : RemoteTheme.tileTop,
                            pressed ? RemoteTheme.tilePressedBottom : RemoteTheme.tileBottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(RemoteTheme.specularRim, lineWidth: 0.6)
                    )
                    .shadow(color: Color.black.opacity(pressed ? 0.25 : 0.4), radius: 8, y: 4)
            )
            .scaleEffect(pressed ? 0.96 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: pressed)
    }
}

/// Press feedback for labeled circular buttons (background lives in the label).
private struct LabeledCirclePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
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
