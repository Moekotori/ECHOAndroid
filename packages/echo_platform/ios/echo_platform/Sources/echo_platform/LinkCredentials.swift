import Flutter
import Foundation
import Security

enum LinkCredentials {
    static func handle(_ call: FlutterMethodCall) -> Any? {
        guard ["load", "save", "remove"].contains(call.method) else {
            return FlutterMethodNotImplemented
        }
        let args = call.arguments as? [String: String]
        guard let origin = (call.arguments as? String) ?? args?["origin"],
              (1...512).contains(origin.utf8.count) else {
            return FlutterError(code: "arguments", message: "Invalid origin", details: nil)
        }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.echo.platform.link",
            kSecAttrAccount as String: origin
        ]
        var status: OSStatus
        switch call.method {
        case "load":
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            if status == errSecSuccess, let data = item as? Data,
               let payload = String(data: data, encoding: .utf8) {
                return payload
            }
            if status == errSecSuccess { status = errSecDecode }
        case "save":
            guard let payload = args?["payload"], (1...4096).contains(payload.utf8.count) else {
                return FlutterError(code: "arguments", message: "Invalid credential", details: nil)
            }
            let fields: [String: Any] = [
                kSecValueData as String: Data(payload.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
            if status == errSecItemNotFound {
                query.merge(fields) { _, new in new }
                status = SecItemAdd(query as CFDictionary, nil)
            }
        default:
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return nil }
        }
        if status == errSecSuccess { return nil }
        return FlutterError(code: "linkCredentials", message: "Keychain unavailable", details: Int(status))
    }
}
