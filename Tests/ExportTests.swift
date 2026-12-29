import AppKit
import PDFKit

@main struct ExportTests {
  static func main() throws {
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }

    func makePage(_ text: String) throws -> URL {
      let url = dir.appendingPathComponent(UUID().uuidString + ".png")
      let image = NSImage(size: NSSize(width: 850, height: 1100))
      image.lockFocus()
      NSColor.white.setFill()
      NSRect(origin: .zero, size: image.size).fill()
      (text as NSString).draw(
        at: NSPoint(x: 90, y: 900),
        withAttributes: [.font: NSFont.systemFont(ofSize: 46), .foregroundColor: NSColor.black])
      image.unlockFocus()
      let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
      try bitmap.representation(using: .png, properties: [:])!.write(to: url)
      return url
    }

    let sample = try makePage("Cedar Ridge Survey")
    let blank = try makePage("")
    for page in [sample, blank] {
      let filtered = try cleanPage(
        page, crop: false, skip: true, gray: false, png: true, wireless: false)
      precondition((filtered == nil) == (page == blank))
    }
    func export(_ pages: [URL], _ format: String) throws -> [URL] {
      try Export(
        files: pages, destination: dir, name: "Report", format: format,
        ocr: format == "PDF", dpi: 150
      ).run()
    }
    let images = try export([sample, blank], "PNG")
    precondition(images.map { $0.lastPathComponent } == ["Report-001.png", "Report-002.png"])
    let scan = try export([sample, blank], "PDF")[0]
    let second = try export([sample], "PDF")[0]
    precondition(second != scan)
    try rotatePDF(scan, index: 0, all: false)
    let pdf = PDFDocument(url: scan)!
    precondition(
      pdf.pageCount == 2 && pdf.page(at: 0)?.rotation == 90 && pdf.page(at: 1)?.rotation == 0)
    precondition(!pdf.findString("Cedar", withOptions: .caseInsensitive).isEmpty)
    do {
      _ = try export([blank], "PDF")
      fatalError("OCR should report an all-blank batch")
    } catch let failure as Failure {
      precondition(failure.message.contains("No text detected"))
    }
    print(
      "Blank filtering, image numbering, OCR, duplicate names, rotation and text search passed.")
  }
}
