import Foundation
import Security
import TransCore

/// 各家服务的密钥存在登录钥匙串里：服务名固定，账号名是服务的 id。密钥不落配置文件，不进日志。
enum Keychain {
    static let service = "app.transperfect.TransPerfect"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    enum Status {
        case missing, ready, needsConfirmation, unavailable
    }

    private static func read(_ provider: LLMProvider, includeKey: Bool) -> (status: Status, key: String?) {
        var q = query(provider.id)
        q[kSecReturnAttributes as String] = true
        if includeKey { q[kSecReturnData as String] = true }
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &out)
        if result == errSecItemNotFound { return (.missing, nil) }
        guard result == errSecSuccess, let item = out as? [String: Any] else { return (.unavailable, nil) }
        guard let origin = provider.normalizedOrigin else { return (.needsConfirmation, nil) }

        // 密钥和来源在同一条记录里，一次读取和更新，避免两者错配。
        let attribute = kSecAttrGeneric as String
        let binding = Data(origin.utf8)
        let stored = item[attribute] as? Data
        if item[attribute] != nil && stored == nil { return (.unavailable, nil) }
        // 旧记录的自定义属性可能缺失或为空。
        if let stored, !stored.isEmpty {
            guard stored == binding else { return (.needsConfirmation, nil) }
        } else {
            guard LLMProvider.presets.contains(where: { $0.id == provider.id && $0.normalizedOrigin == origin })
            else { return (.needsConfirmation, nil) }
            // 设置页只展示状态，首次实际使用时才补写旧预设的来源。
            if includeKey {
                let update = [attribute: binding]
                guard SecItemUpdate(query(provider.id) as CFDictionary, update as CFDictionary) == errSecSuccess
                else { return (.unavailable, nil) }
            }
        }
        guard includeKey else { return (.ready, nil) }
        guard let data = item[kSecValueData as String] as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return (.unavailable, nil) }
        return (.ready, key)
    }

    static func status(for provider: LLMProvider) -> Status {
        read(provider, includeKey: false).status
    }

    static func get(for provider: LLMProvider) -> (status: Status, key: String?) {
        read(provider, includeKey: true)
    }

    @discardableResult
    static func set(_ value: String, for provider: LLMProvider) -> Bool {
        guard let origin = provider.normalizedOrigin, LLMTranslate.endpoint(for: provider) != nil else { return false }
        let attributes = [kSecValueData as String: Data(value.utf8), kSecAttrGeneric as String: Data(origin.utf8)]
        let q = query(provider.id)
        let status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        let item = q.merging(attributes) { _, new in new }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete(_ account: String) -> Bool {
        let status = SecItemDelete(query(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
