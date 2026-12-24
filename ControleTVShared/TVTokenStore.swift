import Foundation

/// Where the pairing credentials issued by each TV are kept (Samsung token, LG client key).
protocol TVTokenStore {
    func token(for id: UUID) -> String?
    @discardableResult func save(_ token: String, for id: UUID) -> Bool
    func delete(for id: UUID)
}

struct KeychainTVTokenStore: TVTokenStore {
    private static let service = "com.alanicolas.controletv.tv"

    func token(for id: UUID) -> String? {
        KeychainStore.read(service: Self.service, account: id.uuidString)
    }

    func save(_ token: String, for id: UUID) -> Bool {
        KeychainStore.save(token, service: Self.service, account: id.uuidString)
    }

    func delete(for id: UUID) {
        KeychainStore.delete(service: Self.service, account: id.uuidString)
    }
}
