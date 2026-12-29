import Foundation

// Exercise only a unique synthetic account, never an existing scanner password.
@main struct KeychainTests {
  static func main() throws {
    let account = "scan-test-" + UUID().uuidString
    let initial = try ScannerKeychain.read(account)
    precondition(initial.isEmpty)
    defer { try? ScannerKeychain.store("", for: account) }
    for value in ["sample-one", "sample-two", ""] {
      try ScannerKeychain.store(value, for: account)
      let retrieved = try ScannerKeychain.read(account)
      precondition(retrieved == value)
    }
    print("Keychain create, read, update, and remove passed.")
  }
}
