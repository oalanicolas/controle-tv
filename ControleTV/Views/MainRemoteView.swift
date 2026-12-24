import SwiftUI

struct MainRemoteView: View {
    @ObservedObject var viewModel: RemoteViewModel
    @ObservedObject var store: TVStore

    var body: some View {
        ZStack {
            RemoteTheme.background.ignoresSafeArea()

            VStack(spacing: 18) {
                topBar

                PairingBannerView(
                    state: viewModel.connectionState,
                    onReconnect: { viewModel.reconnect() }
                )

                utilityRow

                modeSwitcher

                DPadAndTouchpadView(
                    mode: viewModel.inputMode,
                    brand: viewModel.activeTV?.brand ?? .samsung,
                    onKey: { viewModel.press($0) },
                    onMoveCursor: { dx, dy in viewModel.moveTouchpad(dx: dx, dy: dy) },
                    onClickCursor: { viewModel.clickTouchpad() }
                )

                backAndHomeRow

                lowerControlCluster
                    .padding(.top, 6)

                bottomAppsAndNumpadBar
                    .padding(.top, 6)

                Spacer(minLength: 0)
                    .frame(maxHeight: 28)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)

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
                                .fill(Color(red: 0.16, green: 0.18, blue: 0.22))
                                .overlay(Capsule().stroke(RemoteTheme.subtleRim, lineWidth: 1))
                        )
                        .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
                        .padding(.bottom, 76)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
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

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.light()
                viewModel.showDiscoverySheet = true
            } label: {
                HStack(spacing: 9) {
                    Circle()
                        .fill(viewModel.connectionState.dotColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: viewModel.connectionState.dotColor.opacity(0.7), radius: 4)

                    if let tv = viewModel.activeTV {
                        Text(tv.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .lineLimit(1)
                            .fixedSize()
                            .layoutPriority(2)

                    } else {
                        Text("Selecionar TV")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                    }

                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .buttonStyle(TactileButtonStyle(cornerRadius: 20, fillColor: RemoteTheme.surface))

            if viewModel.activeTV != nil {
                Button {
                    Haptics.light()
                    viewModel.showTransportSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: viewModel.activeTransport.symbol)
                            .font(.system(size: 10, weight: .bold))
                        Text(viewModel.activeTransport.label)
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(viewModel.activeTransport == .cloud
                                     ? Color(red: 0.62, green: 0.70, blue: 1.0)
                                     : RemoteTheme.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(RemoteTheme.surface)
                            .overlay(Capsule().stroke(RemoteTheme.subtleRim, lineWidth: 1))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tipo de conexão")
            }

            Spacer(minLength: 4)

            if let vol = viewModel.volumeLevel {
                HStack(spacing: 4) {
                    Image(systemName: viewModel.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("\(vol)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(viewModel.isMuted ? RemoteTheme.powerRed : RemoteTheme.inkSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(RemoteTheme.surface)
                        .overlay(Capsule().stroke(RemoteTheme.subtleRim, lineWidth: 1))
                )
            }

            Button {
                Haptics.light()
                viewModel.showDiscoverySheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(TactileButtonStyle(isCircle: true, fillColor: RemoteTheme.surface))
            .accessibilityLabel("Gerenciar TVs")
        }
    }

    // MARK: - Top Utility Row

    private var utilityRow: some View {
        HStack(spacing: 12) {
            // Power (Crimson)
            Button {
                viewModel.press(.power)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(RemoteTheme.powerRed)
                    Text("Ligar")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(RemoteTheme.powerRed.opacity(0.9))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)
            }
            .buttonStyle(
                TactileButtonStyle(
                    cornerRadius: 16,
                    fillColor: RemoteTheme.powerRed.opacity(0.14),
                    pressedColor: RemoteTheme.powerRed.opacity(0.24),
                    borderColor: RemoteTheme.powerRed.opacity(0.32)
                )
            )

            utilityButton(icon: "rectangle.on.rectangle.angled", label: "Entrada") {
                viewModel.press(.source)
            }

            utilityButton(
                icon: viewModel.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                label: "Mudo",
                isActive: viewModel.isMuted
            ) {
                viewModel.press(.mute)
            }

            utilityButton(icon: "keyboard", label: "Teclado") {
                Haptics.light()
                viewModel.showKeyboardSheet = true
            }
        }
    }

    private func utilityButton(
        icon: String,
        label: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isActive ? RemoteTheme.powerRed : RemoteTheme.inkPrimary)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isActive ? RemoteTheme.powerRed : RemoteTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
        }
        .buttonStyle(
            TactileButtonStyle(
                cornerRadius: 16,
                fillColor: isActive ? RemoteTheme.powerRed.opacity(0.12) : RemoteTheme.keyCap,
                borderColor: isActive ? RemoteTheme.powerRed.opacity(0.28) : nil
            )
        )
    }

    // MARK: - Mode Switcher

    private var modeSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(NavigationInputMode.allCases) { mode in
                let selected = viewModel.inputMode == mode
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                        viewModel.inputMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode == .dpad ? "circle.grid.cross.fill" : "hand.tap.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(mode.rawValue)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(selected ? RemoteTheme.inkPrimary : RemoteTheme.inkSecondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(selected ? RemoteTheme.keyCapPressed : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(RemoteTheme.surface)
                .overlay(Capsule().stroke(RemoteTheme.subtleRim, lineWidth: 1))
        )
    }

    // MARK: - Back & Home Row

    private var backAndHomeRow: some View {
        HStack(spacing: 14) {
            Button {
                viewModel.press(.back)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Voltar")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(RemoteTheme.inkPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
            }
            .buttonStyle(TactileButtonStyle(cornerRadius: 23))

            Button {
                viewModel.press(.home)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Início")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(RemoteTheme.inkPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
            }
            .buttonStyle(TactileButtonStyle(cornerRadius: 23))
        }
    }

    // MARK: - Lower Control Cluster (Volume | Media | Channel)

    private var lowerControlCluster: some View {
        HStack(spacing: 14) {
            // Vertical Volume Rocker
            verticalRocker(
                topSymbol: "plus",
                centerLabel: "VOL",
                bottomSymbol: "minus",
                topAction: { viewModel.press(.volumeUp) },
                bottomAction: { viewModel.press(.volumeDown) }
            )

            // Center Media Controls
            VStack(spacing: 12) {
                Button {
                    viewModel.press(.playPause)
                } label: {
                    Image(systemName: "playpause.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 62)
                }
                .buttonStyle(TactileButtonStyle(cornerRadius: 20))
                .accessibilityLabel("Reproduzir ou pausar")

                HStack(spacing: 12) {
                    Button {
                        viewModel.press(.rewind)
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 18))
                    .accessibilityLabel("Retroceder")

                    Button {
                        viewModel.press(.fastForward)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 18))
                    .accessibilityLabel("Avançar")
                }
            }
            .frame(maxWidth: .infinity)

            // Vertical Channel Rocker
            verticalRocker(
                topSymbol: "chevron.up",
                centerLabel: "CANAL",
                bottomSymbol: "chevron.down",
                topAction: { viewModel.press(.channelUp) },
                bottomAction: { viewModel.press(.channelDown) }
            )
        }
        .frame(height: 150)
    }

    private func verticalRocker(
        topSymbol: String,
        centerLabel: String,
        bottomSymbol: String,
        topAction: @escaping () -> Void,
        bottomAction: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 0) {
            Button(action: topAction) {
                Image(systemName: topSymbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RockerHalfPressStyle())

            Text(centerLabel)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(RemoteTheme.inkTertiary)
                .allowsHitTesting(false)

            Button(action: bottomAction) {
                Image(systemName: bottomSymbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RockerHalfPressStyle())
        }
        .frame(width: 72, height: 128)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(RemoteTheme.keyCap)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(RemoteTheme.rimGradient, lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 10, x: 0, y: 5)
    }

    // MARK: - Bottom Bar (Streaming Apps + Number Pad)

    private var bottomAppsAndNumpadBar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !viewModel.installedApps.isEmpty {
                        ForEach(viewModel.installedApps) { app in
                            Button {
                                viewModel.launchInstalledApp(app)
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(StreamingApp.defaults.first(where: { $0.name.lowercased() == app.name.lowercased() })?.tintColor ?? RemoteTheme.inkSecondary)
                                        .frame(width: 7, height: 7)
                                    Text(app.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(RemoteTheme.inkPrimary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(TactileButtonStyle(cornerRadius: 14, fillColor: RemoteTheme.surface))
                        }
                    } else {
                    ForEach(StreamingApp.defaults) { app in
                        Button {
                            viewModel.launchApp(app)
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(app.tintColor)
                                    .frame(width: 7, height: 7)
                                Text(app.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(RemoteTheme.inkPrimary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(TactileButtonStyle(cornerRadius: 14, fillColor: RemoteTheme.surface))
                    }
                    }
                }
                .padding(.vertical, 2)
            }

            Button {
                Haptics.light()
                viewModel.showNumberPadSheet = true
            } label: {
                Text("123")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .frame(width: 48, height: 38)
            }
            .buttonStyle(TactileButtonStyle(cornerRadius: 14, fillColor: RemoteTheme.keyCap))
            .accessibilityLabel("Teclado numérico")
        }
    }
}

private struct RockerHalfPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.white.opacity(0.08) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
