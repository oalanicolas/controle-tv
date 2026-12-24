import Foundation
import SwiftUI

enum NavigationInputMode: String, CaseIterable, Identifiable {
    case dpad = "Botões"
    case touchpad = "Touchpad"

    var id: String { rawValue }
}

@MainActor
final class RemoteViewModel: ObservableObject {
    @Published var connectionState: TVConnectionState = .disconnected
    @Published var inputMode: NavigationInputMode = .dpad
    @Published var volumeLevel: Int?
    @Published var isMuted: Bool = false
    @Published var externalInputs: [TVInputSource] = []
    @Published var toastMessage: String?

    @Published var showDiscoverySheet: Bool = false
    @Published var showManualAddSheet: Bool = false
    @Published var showKeyboardSheet: Bool = false
    @Published var showNumberPadSheet: Bool = false
    @Published var showInputPickerSheet: Bool = false
    @Published var editingTV: TVDevice?

    @Published var activeTransport: TVTransport = .none
    @Published var transportPreference: TransportPreference = .automatic
    @Published var showCloudAccountsSheet: Bool = false
    @Published var showTransportSheet: Bool = false
    @Published var installedApps: [TVInstalledApp] = []
    @Published var cloudPowerOn: Bool?
    @Published var certificateAlertHost: String?
    @Published var isLockScreenActivityActive: Bool = false
    @Published var showWidgetPreview: Bool = false
    @Published var hardwareVolumeButtonsEnabled: Bool = (UserDefaults.standard.object(forKey: HardwareVolumeInterceptor.enabledKey) as? Bool) ?? true {
        didSet { UserDefaults.standard.set(hardwareVolumeButtonsEnabled, forKey: HardwareVolumeInterceptor.enabledKey) }
    }

    let cloud: CloudAccounts
    let liveActivity = LiveActivityManager()
    let demoCloudRemote: Bool
    private var localState: TVConnectionState = .disconnected
    private var localConnectStartedAt: Date?
    private var cloudMuted = false
    /// SmartThings has no toggle command, so alternate from the last one sent.
    private var cloudPlaying = true
    private var certificateAlertTV: UUID?
    private var locateTask: Task<Void, Never>?
    private var lastLocate: (tv: UUID, date: Date)?
    private var cloudStatusTask: Task<Void, Never>?
    private var certObserver: NSObjectProtocol?

    let store: TVStore
    let discovery: TVDiscoveryService
    let isDemoMode: Bool

    private var controller: TVController?
    private var toastTask: Task<Void, Never>?
    private var isInBackground = false

    var activeTV: TVDevice? {
        store.selectedTV
    }

    init(
        store: TVStore,
        discovery: TVDiscoveryService,
        launchArgs: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.store = store
        self.discovery = discovery
        let demoCloud = launchArgs.contains("--demo-cloud")
        let demoCloudRemote = launchArgs.contains("--demo-cloud-remote")
        let demoWidgetPreview = launchArgs.contains("--demo-widget-preview")
        let demoUI = launchArgs.contains("--demo-ui")
            || demoWidgetPreview
            || launchArgs.contains("--demo-lg")
            || launchArgs.contains("--demo-discovery")
            || launchArgs.contains("--demo-touchpad")
            || demoCloud
            || demoCloudRemote
        self.isDemoMode = demoUI
        self.demoCloudRemote = demoCloudRemote
        self.cloud = CloudAccounts(demo: demoUI)

        if demoUI {
            store.loadDemoDevices()
            if launchArgs.contains("--demo-lg"), let lg = store.savedTVs.first(where: { $0.brand == .lg }) { store.select(lg) }
            connectionState = .connected
            activeTransport = .localWiFi
            volumeLevel = store.selectedTV?.brand == .lg ? 32 : 28
            if demoCloudRemote {
                store.markDemoCloudLinked()
                activeTransport = .cloud
                volumeLevel = 24
            }
            if demoCloud {
                store.markDemoCloudLinked()
                showDiscoverySheet = true
                showCloudAccountsSheet = true
            }
            isMuted = false
            externalInputs = [
                TVInputSource(id: "HDMI_1", label: "Apple TV 4K (HDMI 1)", appId: nil, connected: true),
                TVInputSource(id: "HDMI_2", label: "PlayStation 5 (HDMI 2)", appId: nil, connected: true),
                TVInputSource(id: "HDMI_3", label: "HDMI 3 (eARC)", appId: nil, connected: false)
            ]
            if launchArgs.contains("--demo-touchpad") {
                inputMode = .touchpad
            }
            if launchArgs.contains("--demo-discovery") {
                showDiscoverySheet = true
            }
            if demoWidgetPreview { showWidgetPreview = true }
        } else if let tv = store.selectedTV {
            connect(to: tv)
        } else {
            showDiscoverySheet = true
        }

        certObserver = NotificationCenter.default.addObserver(
            forName: .tvCertificateChanged, object: nil, queue: .main
        ) { [weak self] note in
            let host = note.userInfo?["host"] as? String
            let tvID = (note.userInfo?["tv"] as? String).flatMap(UUID.init(uuidString:))
            Task { @MainActor [weak self] in
                self?.certificateChanged(host: host, tvID: tvID)
            }
        }
    }

    func retrustCertificate() {
        if let id = certificateAlertTV {
            LocalNetworkTLSDelegate.resetPin(for: id.uuidString)
            // A different certificate may be a different device: pair again instead of handing it the old key.
            store.clearToken(for: id)
        }
        certificateAlertHost = nil
        reconnect()
    }

    /// Another certificate at this address usually means the router gave it to another device,
    /// so look for the TV elsewhere before alarming the user.
    private func certificateChanged(host: String?, tvID: UUID?) {
        guard let tv = store.savedTVs.first(where: { $0.id == tvID }) else { return }
        findMovedTV(tv) { [weak self] in
            self?.certificateAlertTV = tv.id
            self?.certificateAlertHost = host
        }
    }

    /// Looks for a TV whose address may have changed and reconnects if it is found somewhere else.
    private func findMovedTV(_ tv: TVDevice, otherwise: (() -> Void)? = nil) {
        guard !isDemoMode, tv.networkId != nil || tv.macAddress != nil else {
            otherwise?()
            return
        }
        lastLocate = (tv.id, Date())
        locateTask?.cancel()
        locateTask = Task { [weak self] in
            let result = await TVDiscoveryService.locate(tv)
            guard let self, !Task.isCancelled, self.activeTV?.id == tv.id else { return }
            if case .moved(let ip) = result, !self.localState.isConnected {
                self.store.updateAddress(for: tv.id, ip: ip)
                self.reconnect()
            } else if !self.localState.isConnected {
                otherwise?()
            }
        }
    }

    private func findAfterFailure(_ tv: TVDevice) {
        if let last = lastLocate, last.tv == tv.id, Date().timeIntervalSince(last.date) < 60 { return }
        findMovedTV(tv)
    }

    /// Applies the addresses seen in a scan to TVs already saved.
    func updateSavedAddresses(from found: [TVDevice]) {
        guard !isDemoMode else { return }
        for device in found {
            guard let saved = store.savedTVs.first(where: { $0.isSameTV(as: device) == true }),
                  saved.ipAddress != device.ipAddress else { continue }
            store.updateAddress(for: saved.id, ip: device.ipAddress)
            if activeTV?.id == saved.id, !localState.isConnected { reconnect() }
        }
    }

    /// Samsung TVs tell their identity over REST instead of the control channel.
    private func learnSamsungIdentity(_ device: TVDevice) {
        guard device.brand == .samsung, device.networkId == nil || device.macAddress == nil else { return }
        Task { [weak self] in
            guard let info = await SamsungTVController.fetchDeviceInfo(ip: device.ipAddress) else { return }
            if let id = info.networkId { self?.store.fillNetworkId(for: device.id, networkId: id) }
            if let mac = info.wifiMac { self?.store.fillMACAddress(for: device.id, mac: mac) }
        }
    }

    func selectAndConnect(_ device: TVDevice) {
        store.upsert(device, select: true)
        if let saved = store.selectedTV {
            connect(to: saved)
        }
        showDiscoverySheet = false
    }

    func connect(to device: TVDevice) {
        locateTask?.cancel()
        controller?.disconnect()
        controller = nil
        volumeLevel = nil
        isMuted = false
        externalInputs = []

        localState = .disconnected
        installedApps = []
        cloudPowerOn = nil
        transportPreference = .automatic
        cloudStatusTask?.cancel()

        if isDemoMode {
            connectionState = .connected
            activeTransport = demoCloudRemote ? .cloud : .localWiFi
            volumeLevel = device.brand == .lg ? 32 : 28
            return
        }

        guard device.hasLocalAddress else {
            controller = nil
            localState = .disconnected
            refreshTransport()
            refreshCloudStatus()
            return
        }

        let newController: TVController
        switch device.brand {
        case .samsung:
            newController = SamsungTVController(device: device)
        case .lg:
            newController = LGTVController(device: device)
        }
        localConnectStartedAt = Date()

        newController.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.localState = newState
            if case .connected = newState {
                self.store.markConnected(for: device.id)
                self.learnSamsungIdentity(device)
            }
            if case .failed = newState, let current = self.activeTV, current.id == device.id {
                self.findAfterFailure(current)
            }
            self.refreshTransport()
        }
        newController.onTokenInvalidated = { [weak self] in
            self?.store.clearToken(for: device.id)
        }
        newController.onAppsUpdate = { [weak self] apps in
            self?.installedApps = apps
            AppGroup.saveInstalledApps(apps, for: device.id)
        }
        newController.onTokenReceived = { [weak self] token in
            self?.store.updateToken(for: device.id, token: token)
        }
        newController.onCommandSendFailed = { [weak self] in
            self?.showToast("Reconectando à TV...")
        }
        newController.onNetworkIdReceived = { [weak self] id in
            self?.store.fillNetworkId(for: device.id, networkId: id)
        }
        newController.onMACReceived = { [weak self] mac in
            self?.store.fillMACAddress(for: device.id, mac: mac)
        }
        newController.onVolumeUpdate = { [weak self] vol, muted in
            if let vol { self?.volumeLevel = vol }
            if let muted { self?.isMuted = muted }
        }
        newController.onInputsUpdate = { [weak self] inputs in
            self?.externalInputs = inputs
        }

        self.controller = newController
        newController.connect()
        refreshTransport()

        scheduleCloudFallback(for: device)
    }

    /// iOS drops the sockets of a suspended app, so close them cleanly and reconnect on return.
    func appDidEnterBackground() {
        guard !isDemoMode, !isInBackground else { return }
        isInBackground = true
        locateTask?.cancel()
        controller?.disconnect()
    }

    func appDidBecomeActive() {
        guard !isDemoMode else { return }
        isLockScreenActivityActive = liveActivity.isActive
        guard isInBackground else {
            // Back from Control Center or a lock too short to reach the background.
            controller?.verifyConnection()
            return
        }
        isInBackground = false
        if store.adoptWidgetSelection(), let tv = activeTV {
            connect(to: tv)
            return
        }
        guard let tv = activeTV, let controller else {
            refreshTransport()
            return
        }
        if transportPreference != .cloud {
            controller.connect()
            scheduleCloudFallback(for: tv)
        }
        refreshTransport()
    }

    private func scheduleCloudFallback(for device: TVDevice) {
        // If local Wi-Fi does not connect within ~1.5 s and cloud is available, switch to cloud.
        if cloudAvailable(for: device) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, self.activeTV?.id == device.id else { return }
                if !self.localState.isConnected, case .connecting = self.localState {
                    self.localState = .failed("Sem resposta pelo Wi-Fi local.")
                }
                if !self.localState.isConnected, case .pairing = self.localState {
                    // keep pairing banner; cloud can still be used meanwhile
                }
                self.refreshTransport()
            }
        }
    }

    // MARK: - Hybrid transport

    func cloudAvailable(for device: TVDevice?) -> Bool {
        guard let device, device.hasCloudLink, let provider = device.cloudProvider else { return false }
        return cloud.hasToken(for: provider)
    }

    var cloudAvailableForActiveTV: Bool { cloudAvailable(for: activeTV) }

    func refreshTransport() {
        guard let tv = activeTV else {
            activeTransport = .none
            connectionState = .disconnected
            return
        }
        if isDemoMode || isInBackground { return }
        let decision = HybridRouting.decide(
            preference: transportPreference,
            hasLocal: tv.hasLocalAddress,
            localState: localState,
            cloudAvailable: cloudAvailable(for: tv)
        )
        let previous = activeTransport
        activeTransport = decision.transport
        switch decision.transport {
        case .localWiFi:
            connectionState = localState
        case .cloud:
            connectionState = .connected
            if previous != .cloud { refreshCloudStatus() }
        case .none:
            connectionState = .disconnected
        }
    }

    func setTransportPreference(_ pref: TransportPreference) {
        transportPreference = pref
        if pref != .cloud, let tv = activeTV, tv.hasLocalAddress, !localState.isConnected, !isDemoMode {
            controller?.connect()
        }
        refreshTransport()
        showTransportSheet = false
    }

    private func refreshCloudStatus() {
        guard let tv = activeTV, let cid = tv.cloudDeviceId, tv.cloudProvider == .smartThings,
              cloud.hasToken(for: .smartThings) else { return }
        cloudStatusTask?.cancel()
        cloudStatusTask = Task { @MainActor [weak self] in
            guard let cloud = self?.cloud,
                  let status = try? await cloud.withSmartThings({ try await $0.status(deviceId: cid) }) else { return }
            guard let self, self.activeTV?.cloudDeviceId == cid else { return }
            if let v = status.volume { self.volumeLevel = v }
            if let m = status.muted { self.isMuted = m; self.cloudMuted = m }
            if let p = status.power { self.cloudPowerOn = (p == "on") }
            if !status.supportedInputs.isEmpty {
                self.externalInputs = status.supportedInputs.map {
                    TVInputSource(id: $0, label: $0.uppercased(), appId: nil, connected: $0 == status.inputSource)
                }
            }
        }
    }

    /// Returns true if the command was routed (locally or to the cloud task).
    @discardableResult
    private func routeCloud(_ work: @escaping (TVDevice, String) async throws -> Void, failureHint: String? = nil) -> Bool {
        guard let tv = activeTV, let cid = tv.cloudDeviceId else { return false }
        Task { @MainActor [weak self] in
            do {
                try await work(tv, cid)
            } catch let error as CloudError {
                if error == .unsupported {
                    self?.showToast("Esse comando precisa do Wi-Fi local")
                } else {
                    self?.showToast(error.errorDescription ?? "Falha na nuvem")
                }
            } catch {
                self?.showToast(failureHint ?? "Falha ao enviar pela nuvem")
            }
        }
        return true
    }

    private func sendCloudKey(_ key: RemoteKey) {
        guard let tv = activeTV, let provider = tv.cloudProvider else { return }
        switch provider {
        case .smartThings:
            if key == .power {
                let turningOn = !(cloudPowerOn ?? true)
                if turningOn, let mac = tv.macAddress, !mac.isEmpty {
                    _ = try? WakeOnLAN.wake(macAddress: mac, ipAddress: tv.hasLocalAddress ? tv.ipAddress : nil)
                }
                cloudPowerOn = turningOn
                routeCloud { [weak self] _, cid in
                    guard let self else { return }
                    try await self.cloud.withSmartThings { try await $0.send(deviceId: cid, capability: "switch", command: turningOn ? "on" : "off") }
                }
                return
            }
            if key == .mute {
                let newMuted = !cloudMuted
                cloudMuted = newMuted
                isMuted = newMuted
                routeCloud { [weak self] _, cid in
                    guard let self else { return }
                    try await self.cloud.withSmartThings { try await $0.send(deviceId: cid, capability: "audioMute", command: newMuted ? "mute" : "unmute") }
                }
                return
            }
            var key = key
            if key == .playPause {
                cloudPlaying.toggle()
                key = cloudPlaying ? .play : .pause
            }
            if key == .source, !externalInputs.isEmpty {
                showInputPickerSheet = true
                return
            }
            guard let cmd = SmartThingsAPI.command(for: key) else {
                showToast("Esse comando precisa do Wi-Fi local")
                return
            }
            if key == .volumeUp { volumeLevel = min(100, (volumeLevel ?? 0) + 1) }
            if key == .volumeDown { volumeLevel = max(0, (volumeLevel ?? 0) - 1) }
            routeCloud { [weak self] _, cid in
                guard let self else { return }
                try await self.cloud.withSmartThings { try await $0.send(deviceId: cid, capability: cmd.capability, command: cmd.command, arguments: cmd.arguments) }
            }
        case .lgThinQ:
            guard let payload = LGThinQAPI.controlPayload(for: key, currentPower: cloudPowerOn == false ? "POWER_OFF" : "POWER_ON") else {
                showToast("Esse comando precisa do Wi-Fi local")
                return
            }
            if key == .power { cloudPowerOn = !(cloudPowerOn ?? true) }
            routeCloud { [weak self] _, cid in
                guard let token = self?.cloud.lgThinQToken else { throw CloudError.unauthorized }
                try await LGThinQClient(token: token).control(deviceId: cid, payload: payload)
            }
        }
    }

    private var usesCloud: Bool {
        refreshTransport()
        return activeTransport == .cloud
    }

    func reconnect() {
        guard let tv = activeTV else {
            showDiscoverySheet = true
            return
        }
        connect(to: tv)
    }

    func addManualTV(name: String, ip: String, brand: TVBrand, mac: String?) {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "\(brand.displayName) (\(trimmedIP))" : trimmedName
        let trimmedMAC = mac?.trimmingCharacters(in: .whitespacesAndNewlines)
        let device = TVDevice(
            name: finalName,
            brand: brand,
            ipAddress: trimmedIP,
            macAddress: (trimmedMAC?.isEmpty ?? true) ? nil : trimmedMAC
        )
        selectAndConnect(device)
        showManualAddSheet = false
    }

    func updateTV(id: UUID, name: String, ip: String, brand: TVBrand, mac: String?) {
        store.updateDetails(id: id, name: name, ipAddress: ip, brand: brand, macAddress: mac)
        if activeTV?.id == id, let updated = store.selectedTV {
            connect(to: updated)
        }
        editingTV = nil
    }

    func deleteTV(_ device: TVDevice) {
        let wasActive = activeTV?.id == device.id
        store.delete(id: device.id)
        if wasActive {
            controller?.disconnect()
            controller = nil
            connectionState = .disconnected
            if let next = store.selectedTV {
                connect(to: next)
            }
        }
    }

    // MARK: - Remote Commands

    func press(_ key: RemoteKey) {
        if key == .power {
            Haptics.heavy()
        } else if key == .enter || key == .home || key == .back {
            Haptics.medium()
        } else {
            Haptics.light()
        }

        if key == .source, activeTransport != .cloud {
            if activeTV?.brand == .lg {
                if !externalInputs.isEmpty {
                    showInputPickerSheet = true
                    return
                } else {
                    controller?.sendKey(.source)
                    showInputPickerSheet = true
                    return
                }
            }
        }

        if isDemoMode {
            handleDemoKey(key)
            return
        }

        guard let tv = activeTV else {
            showDiscoverySheet = true
            return
        }

        if usesCloud {
            sendCloudKey(key)
            return
        }

        // Locally offline: use the cloud when configured; otherwise the controller sends Wake-on-LAN.
        if key == .power, !localState.isConnected {
            if cloudAvailable(for: tv) {
                cloudPowerOn = false
                sendCloudKey(.power)
                return
            }
        }
        controller?.sendKey(key)
    }

    func launchInstalledApp(_ app: TVInstalledApp) {
        Haptics.medium()
        showToast("Abrindo \(app.name)...")
        if isDemoMode { return }
        guard let tv = activeTV else { return }
        Task { [weak self] in
            guard let self else { return }
            var outcome = StreamingAppLauncher.Outcome(success: false, resolvedID: nil, via: "none")
            if tv.hasLocalAddress, !self.usesCloud {
                outcome = tv.brand == .samsung
                    ? await StreamingAppLauncher.launchSamsungLocal(device: tv, service: nil, candidates: [app.id], installed: self.installedApps)
                    : await StreamingAppLauncher.launchLGLocal(device: tv, service: nil, fallbackCandidates: [app.id])
            }
            if !outcome.success, tv.cloudProvider == .smartThings, let cid = tv.cloudDeviceId, !cid.isEmpty {
                outcome = await StreamingAppLauncher.launchSmartThings(cloudDeviceId: cid, candidates: [app.id])
            }
            self.reportLaunch(outcome, name: app.name)
        }
    }

    private func reportLaunch(_ outcome: StreamingAppLauncher.Outcome, name: String) {
        if outcome.success {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(outcome.confirmed ? "\(name) aberto na TV" : "Pedido enviado: \(name)")
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            if outcome.notInstalled {
                showToast("\(name) não está instalado nesta TV")
            } else if activeTV != nil, !connectionState.isConnected {
                showToast("TV desconectada. Toque em tentar de novo.")
            } else {
                showToast("Não consegui abrir \(name)")
            }
        }
    }

    func sendText(_ text: String) {
        Haptics.light()
        if isDemoMode {
            showToast("Texto enviado: \(text)")
            return
        }
        if usesCloud {
            showToast("Esse comando precisa do Wi-Fi local")
            return
        }
        controller?.sendText(text)
    }

    func sendTextEnter() {
        Haptics.medium()
        if isDemoMode {
            showToast("Confirmado na TV")
            return
        }
        controller?.sendEnter()
    }

    func sendTextBackspace() {
        Haptics.light()
        if isDemoMode { return }
        if controller?.sendBackspace() == false {
            showToast("Só dá para apagar o texto que acabou de ser enviado")
        }
    }

    /// Opens a streaming service from the logo grid using the shared robust launch pipeline.
    func launchStreaming(_ app: StreamingApp) {
        Haptics.light()
        if isDemoMode {
            showToast("Abrindo \(app.name)...")
            return
        }
        guard let tv = activeTV else {
            showToast("Selecione uma TV primeiro")
            return
        }
        showToast("Abrindo \(app.name)...")
        let preferCloud = usesCloud
        Task { [weak self] in
            guard let self else { return }
            let outcome = await StreamingAppLauncher.launch(service: app, on: tv, preferCloud: preferCloud)
            self.reportLaunch(outcome, name: app.name)
        }
    }

    func launchApp(_ app: StreamingApp) {
        launchStreaming(app)
    }

    func switchInput(_ input: TVInputSource) {
        Haptics.medium()
        showToast("Entrada: \(input.label)")
        showInputPickerSheet = false
        if isDemoMode { return }
        if usesCloud {
            guard activeTV?.cloudProvider == .smartThings else {
                showToast("Esse comando precisa do Wi-Fi local")
                return
            }
            routeCloud { [weak self] _, cid in
                guard let self else { return }
                try await self.cloud.withSmartThings { try await $0.send(deviceId: cid, capability: "mediaInputSource", command: "setInputSource", arguments: [input.id]) }
            }
            return
        }
        controller?.switchInput(input)
    }

    func moveTouchpad(dx: Int, dy: Int) {
        if isDemoMode { return }
        if activeTransport == .cloud { return }
        controller?.moveCursor(dx: dx, dy: dy)
    }

    func clickTouchpad() {
        Haptics.medium()
        if isDemoMode {
            showToast("OK")
            return
        }
        if usesCloud {
            sendCloudKey(.enter)
            return
        }
        controller?.clickCursor()
    }

    func toggleLockScreenControl() {
        Haptics.light()
        guard let tv = activeTV else {
            showToast("Selecione uma TV primeiro")
            return
        }
        let transport = activeTransport == .cloud ? "Nuvem" : "Wi-Fi"
        if liveActivity.isActive {
            liveActivity.stopAll()
            isLockScreenActivityActive = false
            showToast("Removido da Tela Bloqueada")
        } else {
            let started = liveActivity.start(for: tv, transportLabel: transport)
            isLockScreenActivityActive = started
            showToast(started ? "Fixado na Tela Bloqueada" : "Ative Atividades ao Vivo nos Ajustes")
        }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            toastMessage = message
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                self.toastMessage = nil
            }
        }
    }

    private func handleDemoKey(_ key: RemoteKey) {
        switch key {
        case .volumeUp:
            volumeLevel = min(100, (volumeLevel ?? 28) + 2)
            isMuted = false
        case .volumeDown:
            volumeLevel = max(0, (volumeLevel ?? 28) - 2)
        case .mute:
            isMuted.toggle()
        case .power:
            showToast("Comando de energia enviado")
        default:
            break
        }
    }
}
