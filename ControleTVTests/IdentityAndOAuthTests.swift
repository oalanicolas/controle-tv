import XCTest
@testable import ControleTV

private struct NoTokenStore: TVTokenStore {
    func token(for id: UUID) -> String? { nil }
    func save(_ token: String, for id: UUID) -> Bool { true }
    func delete(for id: UUID) {}
}

@MainActor
final class TVIdentityTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "TVIdentityTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func tv(_ ip: String, id: String?, brand: TVBrand = .lg, mac: String? = nil, name: String = "Nova") -> TVDevice {
        TVDevice(name: name, brand: brand, ipAddress: ip, macAddress: mac, networkId: id)
    }

    func testSameTVAtNewAddressKeepsItsEntry() {
        let store = TVStore(defaults: defaults, tokens: NoTokenStore())
        store.upsert(tv("192.168.1.10", id: "a", name: "Sala"), select: true)
        let original = store.savedTVs[0].id
        store.updateToken(for: original, token: "chave")
        store.upsert(tv("192.168.1.99", id: "a", name: "LG webOS (192.168.1.99)"), select: true)
        XCTAssertEqual(store.savedTVs.count, 1)
        XCTAssertEqual(store.savedTVs[0].id, original)
        XCTAssertEqual(store.savedTVs[0].ipAddress, "192.168.1.99")
        XCTAssertEqual(store.savedTVs[0].name, "Sala")
        XCTAssertEqual(store.savedTVs[0].authToken, "chave")
    }

    func testAnotherTVAtOldAddressDoesNotInheritTheKey() {
        let store = TVStore(defaults: defaults, tokens: NoTokenStore())
        store.upsert(tv("192.168.1.10", id: "a"))
        store.updateToken(for: store.savedTVs[0].id, token: "chave")
        store.upsert(tv("192.168.1.10", id: "b"))
        store.upsert(tv("192.168.1.10", id: "c", brand: .samsung))
        XCTAssertEqual(store.savedTVs.map(\.authToken), ["chave", nil, nil])
    }

    func testMatchingFallsBackToMACThenAddress() {
        XCTAssertEqual(tv("1", id: nil, mac: "AA:BB:CC:11:22:33").isSameTV(as: tv("2", id: "x", mac: "aa-bb-cc-11-22-33")), true)
        XCTAssertNil(tv("1", id: nil).isSameTV(as: tv("1", id: "x")))
        XCTAssertEqual(tv("1", id: "a").isSameTV(as: tv("1", id: "b")), false)
        let store = TVStore(defaults: defaults, tokens: NoTokenStore())
        store.upsert(tv("192.168.1.10", id: nil)) // saved by v1.1, before identities existed
        store.upsert(tv("192.168.1.10", id: "a"))
        XCTAssertEqual(store.savedTVs.map(\.networkId), ["a"])
    }

    func testPinsMoveFromAddressToTV() throws {
        let device = tv("192.168.1.10", id: nil)
        defaults.set(["192.168.1.10": "aa", "192.168.1.77": "bb"], forKey: LocalNetworkTLSDelegate.pinsKey)
        defaults.set(try JSONEncoder().encode([device]), forKey: "com.alanicolas.controletv.savedTVs.v1")
        let store = TVStore(defaults: defaults, tokens: NoTokenStore())
        let pins = { self.defaults.dictionary(forKey: LocalNetworkTLSDelegate.pinsKey) as? [String: String] }
        XCTAssertEqual(pins(), [device.id.uuidString: "aa"])
        store.delete(id: device.id)
        XCTAssertEqual(pins(), [:])
    }

    func testLocateFindsMovedTV() async {
        let saved = tv("192.168.1.10", id: "a")
        let hosts = (1...100).map { "192.168.1.\($0)" }
        let find = { (address: String, id: String) in
            await TVDiscoveryService.locate(saved, hosts: hosts) { ip in
                ip == address ? TVDevice(name: "x", brand: .lg, ipAddress: ip, networkId: id) : nil
            }
        }
        let moved = await find("192.168.1.80", "a")
        XCTAssertEqual(moved, .moved("192.168.1.80"))
        let same = await find("192.168.1.10", "a")
        XCTAssertEqual(same, .sameAddress)
        let other = await find("192.168.1.80", "b")
        XCTAssertEqual(other, .notFound)
    }

    func testSamsungIdentityParsing() {
        let parse = { (s: String) in SamsungTVController.parseDeviceInfo(data: Data(s.utf8))?.networkId }
        XCTAssertEqual(parse(#"{"id":"uuid:B","name":"TV","device":{"duid":"uuid:A"}}"#), "uuid:a")
        XCTAssertEqual(parse(#"{"id":"uuid:B","name":"TV","device":{}}"#), "uuid:b")
        XCTAssertNil(parse(#"{"name":"TV","device":{}}"#))
    }
}

/// Answers SmartThings requests in memory.
private final class StubProtocol: URLProtocol {
    static var handler: ((URLRequest, String) -> (Int, String)?)?
    static var bodies: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { body.append(buffer, count: n) }
            stream.close()
        }
        let text = String(decoding: body, as: UTF8.self)
        DispatchQueue.main.async {
            Self.bodies.append(text)
            guard let (status, json) = Self.handler?(self.request, text) else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let response = HTTPURLResponse(url: self.request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: Data(json.utf8))
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@MainActor
final class SmartThingsOAuthTests: XCTestCase {
    private let app = SmartThingsOAuthApp(clientID: "id", clientSecret: "s+e", redirectURI: "https://exemplo.com.br/retorno")
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var persisted: [SmartThingsOAuthCredential?] = []

    override func setUp() async throws {
        StubProtocol.bodies = []
        StubProtocol.handler = nil
    }

    private func session(signedIn: Bool = true) -> SmartThingsSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let credential = SmartThingsOAuthCredential(
            app: app, accessToken: "a1", refreshToken: "r1", issuedAt: start, expiresAt: start.addingTimeInterval(1000)
        )
        return SmartThingsSession(
            credential: signedIn ? credential : nil, urlSession: URLSession(configuration: config),
            now: { self.clock }, persist: { self.persisted.append($0) }
        )
    }

    private let renewed = #"{"access_token":"a2","refresh_token":"r2","expires_in":1000,"token_type":"bearer"}"#

    func testAuthorizationURLAndCallback() throws {
        let url = try XCTUnwrap(SmartThingsOAuth.authorizationURL(app: app, state: "xyz")).absoluteString
        XCTAssertEqual(url, "https://api.smartthings.com/oauth/authorize?client_id=id&scope=r%3Adevices%3A%2A%20x%3Adevices%3A%2A&response_type=code&redirect_uri=https%3A%2F%2Fexemplo.com.br%2Fretorno&state=xyz")
        func parse(_ query: String) -> SmartThingsOAuth.CallbackResult {
            SmartThingsOAuth.parseCallback(URL(string: app.redirectURI + "?" + query)!, state: "xyz")
        }
        XCTAssertEqual(parse("code=c1&state=xyz"), .code("c1"))
        XCTAssertEqual(parse("code=c1&state=outro"), .invalid)
        XCTAssertEqual(parse("error=access_denied&state=xyz"), .denied)

        func isCallback(_ s: String) -> Bool { SmartThingsOAuth.isCallback(URL(string: s)!, redirectURI: app.redirectURI) }
        XCTAssertTrue(isCallback("https://exemplo.com.br/retorno?code=1"))
        XCTAssertFalse(isCallback("https://exemplo.com.br.golpe.com/retorno?code=1"))
        XCTAssertFalse(isCallback("http://exemplo.com.br/retorno?code=1"))
        XCTAssertFalse(isCallback("https://account.samsung.com/retorno"))
    }

    func testAppValidationRequiresHTTPS() {
        XCTAssertTrue(app.isValid)
        XCTAssertFalse(SmartThingsOAuthApp(clientID: "a", clientSecret: "b", redirectURI: "controletv://x").isValid)
        XCTAssertFalse(SmartThingsOAuthApp(clientID: "a", clientSecret: "", redirectURI: app.redirectURI).isValid)
    }

    func testSignInExchangesCode() async throws {
        StubProtocol.handler = { request, _ in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic " + Data("id:s+e".utf8).base64EncodedString())
            return (200, self.renewed)
        }
        let session = session(signedIn: false)
        try await session.signIn(app: app, code: "c/1")
        XCTAssertEqual(StubProtocol.bodies, ["grant_type=authorization_code&code=c%2F1&client_id=id&redirect_uri=https%3A%2F%2Fexemplo.com.br%2Fretorno"])
        XCTAssertEqual(session.credential?.refreshToken, "r2")
        XCTAssertEqual(persisted.last??.accessToken, "a2")
    }

    func testConcurrentCallsRenewOnlyOnce() async throws {
        StubProtocol.handler = { _, _ in (200, self.renewed) }
        let session = session()
        let early = try await session.accessToken()
        XCTAssertEqual(early, "a1")
        clock = start.addingTimeInterval(800)
        async let first = session.accessToken()
        async let second = session.accessToken()
        async let third = session.accessToken(rejected: "a1")
        let tokens = try await [first, second, third]
        XCTAssertEqual(tokens, ["a2", "a2", "a2"])
        XCTAssertEqual(StubProtocol.bodies, ["grant_type=refresh_token&refresh_token=r1&client_id=id"])
        let late = try await session.accessToken(rejected: "a1") // refused before the renewal finished
        XCTAssertEqual(late, "a2")
        XCTAssertEqual(StubProtocol.bodies.count, 1)
    }

    func testOfflineKeepsLoginAndRefusalAsksForNewOne() async throws {
        let session = session()
        clock = start.addingTimeInterval(800)
        let offline = try await session.accessToken()
        XCTAssertEqual(offline, "a1", "Ainda válido: não deve falhar por falta de internet na renovação")
        clock = start.addingTimeInterval(1200)
        do { _ = try await session.accessToken(); XCTFail("Deveria falhar") } catch CloudError.network {}
        XCTAssertNotNil(session.credential)
        StubProtocol.handler = { _, _ in (400, #"{"error":"invalid_grant"}"#) }
        do { _ = try await session.accessToken(); XCTFail("Deveria falhar") } catch CloudError.unauthorized {}
    }
}
