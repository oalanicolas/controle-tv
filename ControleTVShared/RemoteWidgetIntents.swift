import AppIntents
import Foundation

/// Sends a remote key press to the active TV without opening the app (works from Home Screen, Lock Screen, and Control Center).
struct SendTVKeyIntent: AppIntent {
    static var title: LocalizedStringResource = "Enviar comando à TV"
    static var description = IntentDescription("Envia um botão do controle remoto para a TV ativa.")
    static var openAppWhenRun: Bool = false

    @available(iOS 18.0, *)
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Comando")
    var keyRawValue: String

    init() {
        self.keyRawValue = RemoteKey.playPause.rawValue
    }

    init(key: RemoteKey) {
        self.keyRawValue = key.rawValue
    }

    func perform() async throws -> some IntentResult {
        if let key = RemoteKey(rawValue: keyRawValue) {
            await WidgetCommandRunner.sendKey(key)
        }
        return .result()
    }
}

/// Launches a streaming service directly on the active TV without opening the app.
struct LaunchTVAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Abrir app na TV"
    static var description = IntentDescription("Abre um aplicativo de streaming diretamente na TV ativa.")
    static var openAppWhenRun: Bool = false

    @available(iOS 18.0, *)
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "ID do app")
    var appId: String

    @Parameter(title: "Nome do app")
    var appName: String

    init() {
        self.appId = "netflix"
        self.appName = "Netflix"
    }

    init(app: StreamingApp) {
        self.appId = app.id
        self.appName = app.name
    }

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.launchApp(appId: appId, appName: appName)
        return .result()
    }
}

/// Cycles the active TV to the next saved TV right from the Home Screen or Lock Screen.
struct CycleActiveTVIntent: AppIntent {
    static var title: LocalizedStringResource = "Trocar TV ativa"
    static var description = IntentDescription("Alterna o controle para a próxima TV salva.")
    static var openAppWhenRun: Bool = false

    @available(iOS 18.0, *)
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    init() {}

    func perform() async throws -> some IntentResult {
        _ = await WidgetCommandRunner.cycleActiveTV()
        return .result()
    }
}
