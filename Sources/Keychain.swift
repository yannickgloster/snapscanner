import Foundation
import Security

enum ScannerKeychain {
  static func item(_ address: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "ScanSnapper Wi-Fi",
      kSecAttrAccount as String: address,
    ]
  }
  static func read(_ address: String) throws -> String {
    guard !address.isEmpty else { return "" }
    var query = item(address)
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    let code = SecItemCopyMatching(query as CFDictionary, &result)
    if code == errSecItemNotFound { return "" }
    guard code == errSecSuccess, let data = result as? Data else {
      throw Failure(message: "Could not read scanner password from Keychain (\(code)).")
    }
    return String(decoding: data, as: UTF8.self)
  }
  static func store(_ value: String, for address: String) throws {
    let query = item(address) as CFDictionary
    let code: OSStatus
    if value.isEmpty {
      code = SecItemDelete(query)
      if code == errSecItemNotFound { return }
    } else {
      let change = [kSecValueData as String: Data(value.utf8)]
      let update = SecItemUpdate(query, change as CFDictionary)
      code =
        update == errSecItemNotFound
        ? SecItemAdd(item(address).merging(change) { _, v in v } as CFDictionary, nil) : update
    }
    guard code == errSecSuccess else {
      throw Failure(message: "Keychain could not save this change (\(code)).")
    }
  }
}
