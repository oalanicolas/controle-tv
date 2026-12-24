import SwiftUI

struct TVDiscoverySheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: RemoteViewModel
    @ObservedObject var discovery: TVDiscoveryService
    @ObservedObject var store: TVStore

    @State private var pulseScale: CGFloat = 0.85

    private var foundTVsToShow: [TVDevice] {
        if viewModel.isDemoMode {
            return [
                TVDevice(name: "Escritório · LG OLED", brand: .lg, ipAddress: "192.168.1.73", macAddress: "11:22:33:77:88:99", modelName: "OLED48C4PSA")
            ]
        }
        // A saved TV found at a new address is listed under "Minhas TVs", which updates by itself.
        return discovery.discoveredTVs.filter { store.savedTV(matching: $0) == nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    radarHeader

                    cloudCard

                    lockScreenCard

                    hardwareVolumeCard

                    autoKeyboardCard

                    // Saved TVs
                    if !store.savedTVs.isEmpty {
                        sectionHeader(title: "Minhas TVs")
                        VStack(spacing: 10) {
                            ForEach(store.savedTVs) { tv in
                                savedTVRow(tv)
                            }
                        }
                    }

                    // Discovered TVs
                    sectionHeader(
                        title: "Encontradas na Rede",
                        trailing: discovery.isScanning ? "Buscando..." : nil
                    )

                    if foundTVsToShow.isEmpty {
                        emptyFoundCard
                    } else {
                        VStack(spacing: 10) {
                            ForEach(foundTVsToShow) { tv in
                                discoveredTVRow(tv)
                            }
                        }
                    }

                    // Manual IP Add button
                    Button {
                        Haptics.light()
                        viewModel.showManualAddSheet = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 18))
                            Text("Adicionar TV por IP")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(RemoteTheme.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                    }
                    .buttonStyle(TactileButtonStyle(cornerRadius: 16))
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .background(RemoteTheme.background)
            .navigationTitle("Suas TVs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if store.selectedTV != nil {
                        Button("Fechar") { dismiss() }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Haptics.light()
                        if !viewModel.isDemoMode {
                            discovery.startScan()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
            }
            .onAppear {
                if !viewModel.isDemoMode {
                    discovery.startScan()
                }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    pulseScale = 1.25
                }
            }
            .onReceive(discovery.$discoveredTVs) { viewModel.updateSavedAddresses(from: $0) }
            .onDisappear {
                if !viewModel.isDemoMode {
                    discovery.stopScan()
                }
            }
            .sheet(isPresented: $viewModel.showCloudAccountsSheet) {
                CloudAccountsSheet(viewModel: viewModel, cloud: viewModel.cloud, store: store)
            }
            .sheet(isPresented: $viewModel.showManualAddSheet) {
                ManualAddTVSheet { name, ip, brand, mac in
                    viewModel.addManualTV(name: name, ip: ip, brand: brand, mac: mac)
                }
            }
            .sheet(item: $viewModel.editingTV) { device in
                EditTVSheet(device: device) { id, name, ip, brand, mac in
                    viewModel.updateTV(id: id, name: name, ip: ip, brand: brand, mac: mac)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var radarHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(discovery.isScanning || viewModel.isDemoMode ? 0.14 : 0.06), lineWidth: 1.5)
                    .frame(width: 48, height: 48)
                    .scaleEffect(discovery.isScanning ? pulseScale : 1.0)
                Circle()
                    .fill(RemoteTheme.keyCap)
                    .frame(width: 40, height: 40)
                Image(systemName: "wifi")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text(discovery.isScanning
                     ? "Procurando TVs Samsung e LG..."
                     : (viewModel.isDemoMode ? "3 TVs na rede Wi-Fi" : (discovery.statusMessage ?? "Rede Wi-Fi local")))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                if discovery.isScanning {
                    ProgressView(value: discovery.scanProgress)
                        .tint(RemoteTheme.inkPrimary)
                } else {
                    Text("Certifique-se de que o iPhone e as TVs estão no mesmo Wi-Fi.")
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(RemoteTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(RemoteTheme.subtleRim, lineWidth: 1)
                )
        )
    }

    private var hardwareVolumeCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 38, height: 38)
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Volume pelos botões laterais")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                Text("Com o controle aberto, os botões do iPhone mudam o volume da TV")
                    .font(.system(size: 12))
                    .foregroundStyle(RemoteTheme.inkSecondary)
            }
            Spacer()
            Toggle("", isOn: $viewModel.hardwareVolumeButtonsEnabled)
                .labelsHidden()
                .tint(Color(red: 0.22, green: 0.84, blue: 0.48))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(RemoteTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
        )
    }

    private var autoKeyboardCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 38, height: 38)
                Image(systemName: "keyboard")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Abrir teclado do iPhone automaticamente")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                Text("Quando a TV abrir uma busca, e-mail ou senha, o teclado do iPhone aparece")
                    .font(.system(size: 12))
                    .foregroundStyle(RemoteTheme.inkSecondary)
            }
            Spacer()
            Toggle("", isOn: $viewModel.autoOpenKeyboard)
                .labelsHidden()
                .tint(Color(red: 0.22, green: 0.84, blue: 0.48))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(RemoteTheme.surface)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
        )
    }

    private var lockScreenCard: some View {
        Button {
            viewModel.toggleLockScreenControl()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(viewModel.isLockScreenActivityActive ? 0.16 : 0.08))
                        .frame(width: 38, height: 38)
                    Image(systemName: viewModel.isLockScreenActivityActive ? "lock.fill" : "lock.open")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Controle na Tela Bloqueada")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                    Text(viewModel.isLockScreenActivityActive ? "Ativo na Tela Bloqueada e Ilha Dinâmica" : "Fixar controle rápido sem desbloquear o iPhone")
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                }
                Spacer()
                Text(viewModel.isLockScreenActivityActive ? "Ativo" : "Fixar")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(viewModel.isLockScreenActivityActive ? Color.black : RemoteTheme.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(viewModel.isLockScreenActivityActive ? Color.white.opacity(0.92) : Color.white.opacity(0.10)))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(RemoteTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(RemoteTheme.rimGradient, lineWidth: 0.5))
            )
        }
        .buttonStyle(.plain)
    }

    private var cloudCard: some View {
        Button {
            Haptics.light()
            viewModel.showCloudAccountsSheet = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color(red: 0.45, green: 0.55, blue: 0.95).opacity(0.18))
                        .frame(width: 40, height: 40)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(red: 0.62, green: 0.70, blue: 1.0))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Controlar fora do Wi-Fi")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RemoteTheme.inkPrimary)
                    Text(cloudSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkTertiary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(RemoteTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color(red: 0.45, green: 0.55, blue: 0.95).opacity(0.28), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var cloudSubtitle: String {
        let st = viewModel.cloud.smartThingsConnected
        let lg = viewModel.cloud.lgThinQConnected
        if st && lg { return "SmartThings e LG ThinQ conectados" }
        if st { return "SmartThings conectado · LG ThinQ" }
        if lg { return "LG ThinQ conectado · SmartThings" }
        return "Conectar SmartThings / LG ThinQ"
    }

    private func sectionHeader(title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(RemoteTheme.inkTertiary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(RemoteTheme.inkSecondary)
            }
        }
        .padding(.horizontal, 4)
    }

    private func savedTVRow(_ tv: TVDevice) -> some View {
        let isSelected = store.selectedTV?.id == tv.id
        return HStack(spacing: 12) {
            Button {
                Haptics.medium()
                viewModel.selectAndConnect(tv)
            } label: {
                HStack(spacing: 12) {
                    brandIcon(tv.brand)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(tv.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(RemoteTheme.inkPrimary)
                            brandPill(tv.brand)
                        }
                        Text(tv.addressSummary + (tv.macAddress != nil ? " · WoL ativo" : ""))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(RemoteTheme.inkSecondary)
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color(red: 0.22, green: 0.84, blue: 0.48))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    viewModel.editingTV = tv
                } label: {
                    Label("Editar nome / MAC", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    viewModel.deleteTV(tv)
                } label: {
                    Label("Remover TV", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkSecondary)
                    .frame(width: 32, height: 32)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isSelected ? RemoteTheme.keyCap : RemoteTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(isSelected ? Color.white.opacity(0.16) : RemoteTheme.subtleRim, lineWidth: 1)
                )
        )
    }

    private func discoveredTVRow(_ tv: TVDevice) -> some View {
        Button {
            Haptics.medium()
            viewModel.selectAndConnect(tv)
        } label: {
            HStack(spacing: 12) {
                brandIcon(tv.brand)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(tv.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(RemoteTheme.inkPrimary)
                        brandPill(tv.brand)
                    }
                    Text(tv.ipAddress + (tv.modelName.map { " · \($0)" } ?? ""))
                        .font(.system(size: 12))
                        .foregroundStyle(RemoteTheme.inkSecondary)
                }
                Spacer()
                Text("Conectar")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RemoteTheme.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(RemoteTheme.keyCapPressed))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(RemoteTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(RemoteTheme.subtleRim, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var emptyFoundCard: some View {
        VStack(spacing: 8) {
            Image(systemName: discovery.isScanning ? "dot.radiowaves.left.and.right" : "tv.slash")
                .font(.system(size: 24))
                .foregroundStyle(RemoteTheme.inkTertiary)
            Text(discovery.isScanning
                 ? "Varrendo a rede local..."
                 : "Nenhuma nova TV encontrada")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(RemoteTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(RemoteTheme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(RemoteTheme.subtleRim, lineWidth: 1)
                )
        )
    }

    private func brandIcon(_ brand: TVBrand) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(brand.accentColor.opacity(0.16))
                .frame(width: 40, height: 40)
            Image(systemName: brand.iconName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(brand.accentColor)
        }
    }

    private func brandPill(_ brand: TVBrand) -> some View {
        Text(brand.shortBadge)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(brand.accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(brand.accentColor.opacity(0.16)))
    }
}
