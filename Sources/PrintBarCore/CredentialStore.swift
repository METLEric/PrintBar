import Foundation
import Security

public protocol CredentialStore: AnyObject {
    func load() -> Credentials?
    func save(_ credentials: Credentials) throws
    func delete()
}

public final class KeychainStore: CredentialStore {
    private let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "PrintBar",
        kSecAttrAccount: "Bambu Lab account",
    ]

    public init() {}

    public func load() -> Credentials? {
        var result: CFTypeRef?
        let search = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess else { return nil }
        return (result as? Data).flatMap { try? JSONDecoder().decode(Credentials.self, from: $0) }
    }

    public func save(_ credentials: Credentials) throws {
        delete()
        let item = query.merging([kSecValueData: try JSONEncoder().encode(credentials)]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    public func delete() { SecItemDelete(query as CFDictionary) }
}

public final class MemoryStore: CredentialStore {
    private var value: Credentials?
    public init(_ value: Credentials? = nil) { self.value = value }
    public func load() -> Credentials? { value }
    public func save(_ credentials: Credentials) { value = credentials }
    public func delete() { value = nil }
}
