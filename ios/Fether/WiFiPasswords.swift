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

    /// The Keychain outlives the app, so a new install would join with an old password without asking.
    /// Settings go with the app, which is how a new install is told apart.
    static func clearFromEarlierInstall() {
        let key = "wifiPasswordsAreFromThisInstall"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service] as CFDictionary)
        UserDefaults.standard.set(true, forKey: key)
    }

    private static let service = "Fether Wi-Fi"

    private static func item(_ ssid: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: ssid]
    }
}
