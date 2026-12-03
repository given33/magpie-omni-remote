import Foundation
import Security
import T3MobileCore

enum T3SecretStore {
  private static func query(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "app.magpieomni.remote.t3",
      kSecAttrAccount as String: account,
    ]
  }
  private static func check(_ status: OSStatus) throws {
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }
  static func load() throws -> [PairedHost] {
    try read([PairedHost].self, account: "devices", fallback: [])
  }
  static func familyGrants() throws -> [String: PairedHost] {
    try read([String: PairedHost].self, account: "family-grants", fallback: [:])
  }
  private static func read<T: Decodable>(_ type: T.Type, account: String, fallback: T) throws -> T {
    var q = query(account)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &result)
    if status == errSecItemNotFound { return fallback }
    try check(status)
    guard let data = result as? Data else { throw T3LinkError.response }
    return try JSONDecoder().decode(type, from: data)
  }
  static func save(_ hosts: [PairedHost]) throws {
    try write(hosts, account: "devices")
  }
  static func saveFamily(_ grants: [String: PairedHost]) throws { try write(grants, account: "family-grants") }
  private static func write<T: Encodable>(_ value: T, account: String) throws {
    let query = query(account)
    let attrs: [String: Any] = [
      kSecValueData as String: try JSONEncoder().encode(value),
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
    if status == errSecItemNotFound {
      try check(SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil))
    } else {
      try check(status)
    }
  }
}
