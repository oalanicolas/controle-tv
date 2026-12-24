import Foundation
import SwiftUI

/// Holds cloud account state (SmartThings / LG ThinQ). Tokens live in the Keychain only.
@MainActor
final class CloudAccounts: ObservableObject {
    @Published private(set) var smartThingsConnected = false
    @Published private(set) var lgThinQConnected = false
    @Published var smartThingsTVs: [CloudTVCandidate] = []
    @Published var lgThinQTVs: [CloudTVCandidate] = []
    @Published var smartThingsMessage: String?
    @Published var lgThinQMessage: String?
    @Published var isBusySmartThings = false
    @Published var isBusyLG = false

    let isDemo: Bool

    /// Lasting login; nil credential when the user connected with a 24-hour token instead.
    let smartThingsSession: SmartThingsSession

    init(demo: Bool = false) {
        let load = {
            KeychainStore.read(.smartThingsOAuth)
                .flatMap { try? JSONDecoder().decode(SmartThingsOAuthCredential.self, from: Data($0.utf8)) }
        }
        let saved = demo ? nil : load()
        smartThingsSession = SmartThingsSession(credential: saved, reload: demo ? { nil } : load) { credential in
            if let credential, let data = try? JSONEncoder().encode(credential) {
                KeychainStore.save(String(decoding: data, as: UTF8.self), for: .smartThingsOAuth)
            } else {
                KeychainStore.delete(.smartThingsOAuth)
            }
        }
        self.isDemo = demo
        if demo {
            smartThingsConnected = true
            lgThinQConnected = false
        } else {
            smartThingsConnected = saved != nil || KeychainStore.read(.smartThingsPAT) != nil
            lgThinQConnected = KeychainStore.read(.lgThinQPAT) != nil
        }
    }

    /// Runs a SmartThings call with a valid token, renewing the login once if the API refuses it.
    func withSmartThings<T>(_ work: (SmartThingsClient) async throws -> T) async throws -> T {
        guard !isDemo else { throw CloudError.unauthorized }
        guard smartThingsSession.credential != nil else {
            guard let pat = KeychainStore.read(.smartThingsPAT) else { throw CloudError.unauthorized }
            do {
                return try await work(SmartThingsClient(token: pat))
            } catch CloudError.unauthorized {
                smartThingsMessage = "O token do SmartThings venceu: ele dura só 24 horas. Desconecte e gere outro, ou use o login permanente."
                throw CloudError.expiredToken
            }
        }
        do {
            let token = try await smartThingsSession.accessToken()
            do {
                return try await work(SmartThingsClient(token: token))
            } catch CloudError.unauthorized {
                let renewed = try await smartThingsSession.accessToken(rejected: token)
                return try await work(SmartThingsClient(token: renewed))
            }
        } catch CloudError.unauthorized {
            smartThingsMessage = "O login do SmartThings não é mais válido. Desconecte e entre de novo."
            throw CloudError.expiredToken
        }
    }

    func signInSmartThings(app: SmartThingsOAuthApp, result: SmartThingsOAuth.CallbackResult, store: TVStore) async {
        guard case .code(let code) = result else {
            smartThingsMessage = result == .denied ? "A autorização foi recusada na página da Samsung." : "Resposta de login inválida. Tente novamente."
            return
        }
        isBusySmartThings = true
        do {
            try await smartThingsSession.signIn(app: app, code: code)
            KeychainStore.delete(.smartThingsPAT)
            smartThingsConnected = true
        } catch {
            isBusySmartThings = false
            smartThingsMessage = error as? CloudError == .unauthorized
                ? "A Samsung recusou o login. Confira o Client ID, o Client Secret e o endereço de retorno."
                : ((error as? CloudError)?.errorDescription ?? "Não foi possível entrar no SmartThings.")
            return
        }
        await refreshSmartThings(store: store)
    }

    var lgThinQToken: String? { isDemo ? nil : KeychainStore.read(.lgThinQPAT) }

    func hasToken(for provider: TVCloudProvider) -> Bool {
        if isDemo { return provider == .smartThings }
        switch provider {
        case .smartThings: return smartThingsConnected
        case .lgThinQ: return lgThinQConnected
        }
    }

    /// Saves the SmartThings PAT after verifying it, then returns the TVs found in the account.
    func connectSmartThings(pat: String, store: TVStore) async {
        let token = pat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            smartThingsMessage = "Cole o token do SmartThings."
            return
        }
        isBusySmartThings = true
        defer { isBusySmartThings = false }
        do {
            let tvs = try await SmartThingsClient(token: token).listTVs()
            smartThingsSession.signOut()
            KeychainStore.save(token, for: .smartThingsPAT)
            smartThingsConnected = true
            smartThingsTVs = tvs
            store.mergeCloudTVs(tvs)
            smartThingsMessage = tvs.isEmpty
                ? "Conectado, mas nenhuma TV foi encontrada nesta conta SmartThings."
                : "Conectado · \(tvs.count) TV(s) encontrada(s)."
        } catch {
            smartThingsMessage = (error as? CloudError)?.errorDescription ?? "Não foi possível conectar ao SmartThings."
        }
    }

    func refreshSmartThings(store: TVStore) async {
        isBusySmartThings = true
        defer { isBusySmartThings = false }
        do {
            let tvs = try await withSmartThings { try await $0.listTVs() }
            smartThingsTVs = tvs
            store.mergeCloudTVs(tvs)
            smartThingsMessage = "\(tvs.count) TV(s) na conta SmartThings."
        } catch {
            smartThingsMessage = (error as? CloudError)?.errorDescription ?? "Falha ao buscar TVs."
        }
    }

    func disconnectSmartThings(store: TVStore) {
        KeychainStore.delete(.smartThingsPAT)
        smartThingsSession.signOut()
        smartThingsConnected = false
        smartThingsTVs = []
        smartThingsMessage = nil
        store.unlinkCloud(provider: .smartThings)
    }

    func connectLGThinQ(pat: String, store: TVStore) async {
        let token = pat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            lgThinQMessage = "Cole o token do LG ThinQ."
            return
        }
        isBusyLG = true
        defer { isBusyLG = false }
        do {
            let client = LGThinQClient(token: token)
            let total = try await client.validate()
            let tvs = try await client.listTVs()
            KeychainStore.save(token, for: .lgThinQPAT)
            lgThinQConnected = true
            lgThinQTVs = tvs
            store.mergeCloudTVs(tvs)
            if tvs.isEmpty {
                lgThinQMessage = "Conectado (\(total) aparelho(s) na conta), mas nenhuma TV LG apareceu. A API LG ThinQ Connect hoje lista principalmente eletrodomésticos; para TVs LG use o Wi-Fi local."
            } else {
                lgThinQMessage = "Conectado · \(tvs.count) TV(s) encontrada(s)."
            }
        } catch {
            lgThinQMessage = (error as? CloudError)?.errorDescription ?? "Não foi possível conectar ao LG ThinQ."
        }
    }

    func disconnectLGThinQ(store: TVStore) {
        KeychainStore.delete(.lgThinQPAT)
        lgThinQConnected = false
        lgThinQTVs = []
        lgThinQMessage = nil
        store.unlinkCloud(provider: .lgThinQ)
    }
}
