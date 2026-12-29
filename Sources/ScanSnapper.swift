import SwiftUI

@main struct ScannerApp: App {
  var body: some Scene {
    Window("ScanSnapper", id: "library") { Library() }.defaultSize(width: 1140, height: 720)
  }
}
