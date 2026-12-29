import SwiftUI

@MainActor final class ButtonListener: ObservableObject {
  @Published var status = "Connecting…"
  @Published var presses = 0
  var network: Wireless?
  private var process: Process?
  private var input: Pipe?
  private var enabled = false
  private var retry: Task<Void, Never>?
  func set(_ on: Bool) {
    enabled = on
    retry?.cancel()
    retry = nil
    if on {
      start()
    } else {
      status = "Paused"
      try? input?.fileHandleForWriting.close()
      input = nil
    }
  }
  func pauseAndWait() async {
    set(false)
    while process != nil { try? await Task.sleep(nanoseconds: 30_000_000) }
  }
  private func start() {
    guard enabled, process == nil, let drivers = Bundle.main.privateFrameworksURL,
      let resources = Bundle.main.resourcePath
    else { return }
    let p = Process()
    let command = Pipe()
    let response = Pipe()
    let wifi = network
    if let wifi, wifi.ip.isEmpty {
      status = "Set up Wi-Fi"
      return
    }
    p.executableURL = drivers.appendingPathComponent(wifi == nil ? "ScanButton" : "Wireless")
    if let wifi {
      p.arguments = ["watch", wifi.ip]
      p.standardError = response
    }
    p.environment = ["SANE_CONFIG_DIR": resources, "LD_LIBRARY_PATH": drivers.path]
    p.standardInput = command
    p.standardOutput = response
    do { try p.run() } catch {
      status = "Button listener unavailable"
      return
    }
    process = p
    input = command
    Task {
      let stream = response.fileHandleForReading
      if let wifi {
        try? command.fileHandleForWriting.write(contentsOf: Data((wifi.password + "\n").utf8))
      }
      var note = ""
      while true {
        let bytes = await Task.detached { stream.availableData }.value
        if bytes.isEmpty { break }
        let line = String(decoding: bytes, as: UTF8.self).trimmingCharacters(
          in: .whitespacesAndNewlines)
        if enabled && input === command {
          if line.hasSuffix("ready") || line.hasSuffix("empty") {
            status = line.hasSuffix("empty") ? "Load paper" : "Ready"
          } else {
            note = line
            status = note
          }
        }
      }
      let code = await Task.detached {
        p.waitUntilExit()
        return p.terminationStatus
      }.value
      let current = input === command
      input = nil
      process = nil
      guard enabled else { return }
      if current && code == 10 {
        status = "Paused"
        presses += 1
      } else {
        status = note.isEmpty ? "Offline · reconnecting…" : note
        if current && code == 5 { return }
        retry = Task {
          try? await Task.sleep(nanoseconds: current ? 3_000_000_000 : 200_000_000)
          if !Task.isCancelled { start() }
        }
      }
    }
  }
}
