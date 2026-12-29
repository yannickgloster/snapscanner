import SwiftUI

extension Library {
  func searchWiFi() {
    searching = true
    networkNote = "Looking for iX500 scanners…"
    Task {
      do {
        let found = try await Task.detached {
          try Wireless(ip: "255.255.255.255", password: "").run("find")
        }.value
        let list = Array(Set(found.components(separatedBy: "\n"))).sorted()
        candidate = list.first ?? ""
        networkNote =
          "Found " + list.joined(separator: ", ") + ". Confirm the address before connecting."
      } catch { networkNote = error.localizedDescription }
      searching = false
    }
  }
  var connectionSheet: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label("Connect over Wi-Fi", systemImage: "wifi").font(.title2.bold())
      Text(
        "Use a trusted local network. The iX500 sends scans without encryption. Set up Wi-Fi once in ScanSnap Home, then unplug USB to test."
      )
      HStack {
        TextField("Scanner IPv4 address", text: $candidate)
        Button("Find scanner", action: searchWiFi).disabled(searching)
      }
      SecureField("Scanner password (optional)", text: $entered).onChange(of: candidate) { _, ip in
        entered = ""
        var parsed = in_addr()
        if inet_pton(AF_INET, ip, &parsed) == 1 {
          do { entered = try ScannerKeychain.read(ip) } catch {
            networkNote = error.localizedDescription
          }
        }
      }
      Text(
        "Leave blank for the factory setting. Custom scanner passwords are stored in your Mac’s Keychain. Clearing the field removes the saved password for this address."
      ).font(.callout).foregroundStyle(.secondary)
      if !networkNote.isEmpty { Text(networkNote).font(.callout).textSelection(.enabled) }
      HStack {
        Spacer()
        Button("Cancel") {
          entered = ""
          setup = false
        }.keyboardShortcut(.cancelAction)
        Button("Connect") {
          let ip = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
          var a = in_addr()
          guard inet_pton(AF_INET, ip, &a) == 1 && !ip.hasSuffix(".255") && ip != "0.0.0.0" else {
            networkNote = "Enter a valid scanner IPv4 address."
            return
          }
          guard entered.utf8.count <= 16 && entered.utf8.allSatisfy({ $0 >= 32 && $0 < 127 }) else {
            networkNote = "Use up to 16 ASCII characters."
            return
          }
          do { try ScannerKeychain.store(entered, for: ip) } catch {
            networkNote = error.localizedDescription
            return
          }
          address = ip
          secret = entered
          entered = ""
          route = "Auto"
          setup = false
        }.disabled(searching || candidate.isEmpty).keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 450).fixedSize(horizontal: false, vertical: true)
  }
}
