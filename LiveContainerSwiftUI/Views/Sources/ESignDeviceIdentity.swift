//
//  ESignDeviceIdentity.swift
//  LiveContainerSwiftUI
//
//  Stable device identity used for source unlocking, plus a minimal Keychain
//  wrapper shared with the unlock store.
//

import Foundation
import Security

enum ESignKeychain {

    static let service = "com.kdt.livecontainer.esources"

    @discardableResult
    static func save(_ data: Data, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess {
            // Fall back to the app group defaults so unlocking keeps working on
            // builds without a usable keychain.
            UserDefaults.standard.set(data, forKey: "ESignKeychain.\(account)")
            return false
        }
        return true
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return data
        }
        return UserDefaults.standard.data(forKey: "ESignKeychain.\(account)")
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "ESignKeychain.\(account)")
    }
}

/// A stable pseudo-UDID. Real hardware UDIDs are not reachable from a sandboxed
/// app, so we derive a stable identifier once and keep it in the keychain. It is
/// presented to the user (and sent to the source) in the usual UDID shape.
final class ESignDeviceIdentity: @unchecked Sendable {

    static let shared = ESignDeviceIdentity()

    private let lock = NSLock()
    private var cached: String?

    private static let account = "deviceIdentifier.v1"

    var identifier: String {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        if let data = ESignKeychain.load(account: Self.account),
           let stored = String(data: data, encoding: .utf8),
           !stored.isEmpty {
            cached = stored
            return stored
        }
        let generated = Self.generateIdentifier()
        ESignKeychain.save(Data(generated.utf8), account: Self.account)
        cached = generated
        return generated
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        ESignKeychain.delete(account: Self.account)
        cached = nil
        _ = identifier
    }

    private static func generateIdentifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 12)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let head = String(hex.prefix(8))
        let tail = String(hex.suffix(16))
        return "\(head)-\(tail)"
    }
}
