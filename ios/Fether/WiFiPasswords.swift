import Foundation
import Security

/// Passwords for the networks Fether rejoins, in the Keychain and only on this phone.
/// iOS doesn't let an app use the ones saved in iOS Settings, so the driver enters each once.
/// An empty password means the driver said the network is open.
enum WiFiPasswords {
    static func password(for ssid: String) -> String? {
        var query = item(ssid)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return String(decoding: result as? Data ?? Data(), as: UTF8.self)
    }

    static func save(_ password: String, for ssid: String) {
        remove(for: ssid)
        var query = item(ssid)
        query[kSecValueData as String] = Data(password.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(query as CFDictionary, nil)
    }

    static func remove(for ssid: String) {
        SecItemDelete(item(ssid) as CFDictionary)
    }

    private static func item(_ ssid: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Fether Wi-Fi",
         kSecAttrAccount as String: ssid]
    }
}
