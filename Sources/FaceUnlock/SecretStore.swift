import CryptoKit
import FaceUnlockCore
import Foundation
import Security

/// Секреты в Keychain: пароль входа и ключ шифрования шаблонов.
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` + `kSecAttrSynchronizable = false`:
/// не синхронизируется в iCloud, не переносится в бэкапы на другое устройство.
///
/// Важно: элементы файлового login keychain привязаны к подписи приложения. Подписывайте сборку
/// постоянной identity (Apple Development) — иначе после пересборки macOS спросит доступ, а на экране
/// блокировки этот запрос не увидеть.
enum SecretStore {
    static let service = "com.lielon.FaceUnlock"
    enum Account: String {
        case loginPassword = "login-password"
        case templateKey = "template-key"
    }

    enum KeychainError: Error, CustomStringConvertible {
        case status(OSStatus)
        var description: String {
            if case .status(let s) = self {
                return (SecCopyErrorMessageString(s, nil) as String?) ?? "OSStatus \(s)"
            }
            return "keychain"
        }
    }

    private static func baseQuery(_ account: Account) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account.rawValue,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
        ]
    }

    static func save(_ data: Data, for account: Account) throws {
        SecItemDelete(baseQuery(account) as CFDictionary)
        var q = baseQuery(account)
        q[kSecValueData] = data
        q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecAttrLabel] = "FaceUnlock (\(account.rawValue))"
        let st = SecItemAdd(q as CFDictionary, nil)
        guard st == errSecSuccess else { throw KeychainError.status(st) }
    }

    static func load(_ account: Account) throws -> Data? {
        var q = baseQuery(account)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecItemNotFound { return nil }
        guard st == errSecSuccess else { throw KeychainError.status(st) }
        return out as? Data
    }

    /// Проверка наличия без чтения данных (не вызывает запрос доступа).
    static func exists(_ account: Account) -> Bool {
        var q = baseQuery(account)
        q[kSecReturnAttributes] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }

    static func delete(_ account: Account) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    static func templateKey(createIfMissing: Bool) throws -> SymmetricKey? {
        if let data = try load(.templateKey) { return SymmetricKey(data: data) }
        guard createIfMissing else { return nil }
        let key = SymmetricKey(size: .bits256)
        try save(key.withUnsafeBytes { Data($0) }, for: .templateKey)
        return key
    }
}

/// Загрузка/сохранение зашифрованной базы шаблонов.
enum TemplateRepository {
    static func load() throws -> TemplateDatabase {
        guard let data = try? Data(contentsOf: FaceUnlockPaths.templatesFile) else { return TemplateDatabase() }
        guard let key = try SecretStore.templateKey(createIfMissing: false) else {
            throw TemplateCryptoError.wrongKey
        }
        return try TemplateCrypto.open(data, key: key)
    }

    static func save(_ db: TemplateDatabase) throws {
        guard let key = try SecretStore.templateKey(createIfMissing: true) else { return }
        try JSONFileStore.writeSecure(try TemplateCrypto.seal(db, key: key), to: FaceUnlockPaths.templatesFile)
    }

    static func wipe() {
        try? FileManager.default.removeItem(at: FaceUnlockPaths.templatesFile)
        SecretStore.delete(.templateKey)
    }
}
