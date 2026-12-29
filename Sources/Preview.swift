import PDFKit
import SwiftUI
import UniformTypeIdentifiers

func copyFile(_ url: URL) {
  let p = NSPasteboard.general
  p.clearContents()
  p.writeObjects([url as NSURL])
}
func copyString(_ text: String) {
  let p = NSPasteboard.general
  p.clearContents()
  p.setString(text, forType: .string)
}
final class DocumentView: PDFView {
  var monitor: Any?
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let m = monitor {
      NSEvent.removeMonitor(m)
      monitor = nil
    }
    guard window != nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) {
      [weak self] e in
      guard let v = self, e.window === v.window,
        e.type == .rightMouseDown || e.modifierFlags.contains(.control),
        v.visibleRect.contains(v.convert(e.locationInWindow, from: nil)),
        v.document?.documentURL != nil
      else { return e }
      let menu = NSMenu()
      func add(_ name: String, _ selector: Selector) {
        let item = menu.addItem(withTitle: name, action: selector, keyEquivalent: "")
        item.target = v
      }
      if !(v.currentSelection?.string ?? "").isEmpty {
        add("Copy Selected Text", #selector(DocumentView.copyText))
      }
      add("Select All", #selector(DocumentView.selectAll(_:)))
      add("Copy Page as Image", #selector(DocumentView.copyPage))
      menu.addItem(.separator())
      add("Copy File", #selector(DocumentView.fileCopy))
      add("Copy Filename", #selector(DocumentView.filenameCopy))
      add("Copy Path", #selector(DocumentView.pathCopy))
      add("Show in Finder", #selector(DocumentView.revealFile))
      add("Open", #selector(DocumentView.openFile))
      NSMenu.popUpContextMenu(menu, with: e, for: v)
      return nil
    }
  }
  @objc func copyText() { if let s = currentSelection?.string { copyString(s) } }
  @objc func copyPage() {
    if let page = currentPage {
      let p = NSPasteboard.general
      p.clearContents()
      p.writeObjects([page.thumbnail(of: NSSize(width: 2400, height: 3200), for: .cropBox)])
    }
  }
  @objc func fileCopy() { if let u = document?.documentURL { copyFile(u) } }
  @objc func filenameCopy() { if let u = document?.documentURL { copyString(u.lastPathComponent) } }
  @objc func pathCopy() { if let u = document?.documentURL { copyString(u.path) } }
  @objc func revealFile() {
    if let u = document?.documentURL { NSWorkspace.shared.activateFileViewerSelecting([u]) }
  }
  @objc func openFile() { if let u = document?.documentURL { NSWorkspace.shared.open(u) } }
}
func rotatePDF(_ url: URL, index: Int, all: Bool) throws {
  let original = try Data(contentsOf: url)
  guard let doc = PDFDocument(data: original), !doc.isEncrypted, doc.allowsDocumentAssembly,
    doc.page(at: index) != nil
  else { throw Failure(message: "This PDF is protected or unreadable.") }
  var angles = [Int]()
  for i in 0..<doc.pageCount {
    guard let page = doc.page(at: i) else { throw Failure(message: "Cannot read page.") }
    if all || i == index { page.rotation = (page.rotation + 90) % 360 }
    angles.append(page.rotation)
  }
  guard let bytes = doc.dataRepresentation(), let check = PDFDocument(data: bytes),
    check.pageCount == angles.count,
    angles.indices.allSatisfy({ check.page(at: $0)?.rotation == angles[$0] })
  else { throw Failure(message: "Cannot verify rotated pages.") }
  guard try Data(contentsOf: url, options: .mappedIfSafe) == original else {
    throw Failure(message: "The file changed. Reopen it before rotating.")
  }
  try bytes.write(to: url, options: .atomic)
}
final class PreviewLink { weak var view: PDFView? }
struct PreviewPane: NSViewRepresentable {
  let link: PreviewLink
  let url: URL
  func makeNSView(context: Context) -> PDFView {
    let view = DocumentView()
    link.view = view
    view.backgroundColor = .windowBackgroundColor
    view.displayMode = .singlePageContinuous
    view.autoScales = true
    return view
  }
  func updateNSView(_ view: PDFView, context: Context) {
    if view.document?.documentURL != url {
      view.document = PDFDocument(url: url)
      view.autoScales = true
    }
  }
}
