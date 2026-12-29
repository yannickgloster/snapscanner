import CoreText
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct SearchLayer {
  static func add(_ input: URL, _ output: URL) throws {
    guard let src = CGPDFDocument(input as CFURL), let document = PDFDocument(url: input),
      let context = CGContext(output as CFURL, mediaBox: nil, nil)
    else { throw Failure(message: "Cannot open OCR input.") }
    var expected = [Int]()
    for index in 0..<src.numberOfPages {
      try autoreleasepool {
        guard let page = src.page(at: index + 1) else {
          throw Failure(message: "Cannot load page for OCR.")
        }
        let box = page.getBoxRect(.cropBox)
        let sideways = abs(page.rotationAngle) % 180 == 90
        var rect = CGRect(
          origin: .zero, size: sideways ? CGSize(width: box.height, height: box.width) : box.size)
        let data = Data(bytes: &rect, count: MemoryLayout<CGRect>.size)
        context.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
        func draw(_ ctx: CGContext, _ r: CGRect) {
          ctx.saveGState()
          ctx.concatenate(
            page.getDrawingTransform(.cropBox, rect: r, rotate: 0, preserveAspectRatio: true))
          ctx.drawPDFPage(page)
          ctx.restoreGState()
        }
        draw(context, rect)
        var resources: CGPDFDictionaryRef?
        var fonts: CGPDFDictionaryRef?
        let hasFonts =
          page.dictionary.map { CGPDFDictionaryGetDictionary($0, "Resources", &resources) } == true
          && resources.map { CGPDFDictionaryGetDictionary($0, "Font", &fonts) } == true
          && fonts.map { CGPDFDictionaryGetCount($0) > 0 } == true
        if !hasFonts
          || (document.page(at: index)?.string ?? "").trimmingCharacters(
            in: .whitespacesAndNewlines
          ).isEmpty
        {
          let scale = min(4.17, 3500 / max(rect.width, rect.height))
          let w = Int(rect.width * scale)
          let h = Int(rect.height * scale)
          guard
            let bitmap = CGContext(
              data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
          else { throw Failure(message: "Cannot render page for OCR.") }
          let pixels = CGRect(x: 0, y: 0, width: w, height: h)
          bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
          bitmap.fill(pixels)
          bitmap.scaleBy(x: CGFloat(w) / rect.width, y: CGFloat(h) / rect.height)
          draw(bitmap, rect)
          guard let image = bitmap.makeImage() else { throw Failure(message: "Cannot read scan.") }
          let request = VNRecognizeTextRequest()
          request.recognitionLevel = .accurate
          request.usesLanguageCorrection = true
          request.automaticallyDetectsLanguage = false
          request.minimumTextHeight = 0.003
          try VNImageRequestHandler(cgImage: image).perform([request])
          var count = 0
          for result in request.results ?? [] {
            guard let candidate = result.topCandidates(1).first else { continue }
            let string = candidate.string
            let frame = result.boundingBox
            let line = CTLineCreateWithAttributedString(
              NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 12)])
            )
            var asc: CGFloat = 0
            var desc: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &asc, &desc, nil)
            guard width > 0, asc + desc > 0, frame.width > 0, frame.height > 0 else { continue }
            context.saveGState()
            context.translateBy(x: frame.minX * rect.width, y: frame.minY * rect.height)
            context.scaleBy(
              x: frame.width * rect.width / width, y: frame.height * rect.height / (asc + desc))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: 0, y: desc)
            context.setTextDrawingMode(.invisible)
            CTLineDraw(line, context)
            context.restoreGState()
            count += 1
          }
          if count > 0 { expected.append(index) }
        } else {
          expected.append(index)
        }
        context.endPDFPage()
      }
    }
    context.closePDF()
    guard !expected.isEmpty else {
      throw Failure(
        message: "No text detected. Pages kept. Retry or turn off OCR to save an image-only PDF.")
    }
    guard let verified = PDFDocument(url: output), verified.pageCount == src.numberOfPages,
      expected.allSatisfy({
        !(verified.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
          .isEmpty
      })
    else { throw Failure(message: "Text verification failed. Scans kept for retry.") }
  }
}

struct Export {
  var chosen: URL? = nil
  let files: [URL], destination: URL, name: String, format: String, ocr: Bool, dpi: Int
  func run() throws -> [URL] {
    try fm.createDirectory(at: destination, withIntermediateDirectories: true)
    var base = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if ["pdf", "png", "jpeg", "jpg"].contains((base as NSString).pathExtension.lowercased()) {
      base = (base as NSString).deletingPathExtension
    }
    if base.isEmpty { base = friendly(Date()) }
    guard !base.hasPrefix("."), !base.contains("/"), !base.contains(":") else {
      throw Failure(message: "Enter a filename without /, : or a leading dot.")
    }
    let stage = destination.appendingPathComponent(".ix500-" + UUID().uuidString)
    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: stage) }
    let doc = PDFDocument()
    var inputs = [PDFDocument]()
    var pairs = [(URL, URL)]()
    var suffix = 1
    func target(_ i: Int, _ ext: String) -> URL {
      if let chosen = chosen, format == "PDF" || files.count == 1 { return chosen }
      let n = files.count > 1 && format != "PDF" ? String(format: "-%03d", i + 1) : ""
      return destination.appendingPathComponent(
        base + (suffix == 1 ? "" : " (\(suffix))") + n + "." + ext)
    }
    while (chosen == nil || (files.count > 1 && format != "PDF"))
      && files.indices.contains(where: { i in
        fm.fileExists(atPath: target(i, format.lowercased()).path)
      })
    { suffix += 1 }
    func staged(_ i: Int, _ ext: String) -> URL {
      let final = target(i, ext)
      let u = stage.appendingPathComponent(final.lastPathComponent)
      pairs.append((u, final))
      return u
    }
    for (i, u) in files.enumerated() {
      try autoreleasepool {
        if u.pathExtension.lowercased() == "pdf" {
          guard let src = PDFDocument(url: u), !src.isLocked, src.pageCount > 0 else {
            throw Failure(message: "Cannot open \(u.lastPathComponent)")
          }
          inputs.append(src)
          for index in 0..<src.pageCount {
            guard let page = src.page(at: index)?.copy() as? PDFPage else {
              throw Failure(message: "Cannot read page.")
            }
            doc.insert(page, at: doc.pageCount)
          }
          return
        }
        if format != "PDF" {
          guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
            CGImageSourceGetStatus(src) == .statusComplete
          else { throw Failure(message: "Incomplete image.") }
          try fm.copyItem(at: u, to: staged(i, format.lowercased()))
          return
        }
        guard let image = NSImage(contentsOf: u), let rep = image.representations.first else {
          throw Failure(message: "Cannot read \(u.lastPathComponent)")
        }
        image.size = NSSize(
          width: Double(rep.pixelsWide) * 72 / Double(dpi),
          height: Double(rep.pixelsHigh) * 72 / Double(dpi))
        guard let page = PDFPage(image: image) else {
          throw Failure(message: "Cannot create page.")
        }
        doc.insert(page, at: doc.pageCount)
      }
    }
    if format == "PDF" {
      let out = staged(0, "pdf")
      let raw = ocr ? stage.appendingPathComponent(UUID().uuidString + ".pdf") : out
      guard doc.pageCount > 0, doc.write(to: raw), let saved = PDFDocument(url: raw),
        saved.pageCount == doc.pageCount
      else { throw Failure(message: "Could not verify PDF.") }
      if ocr {
        try SearchLayer.add(raw, out)
      }
    }
    for (a, b) in pairs {
      if b == chosen && fm.fileExists(atPath: b.path) {
        _ = try fm.replaceItemAt(b, withItemAt: a)
      } else {
        try fm.moveItem(at: a, to: b)
      }
    }
    return pairs.map { $0.1 }
  }
}
func friendly(_ date: Date) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.dateFormat = "MMM d, yyyy 'at' h.mm a"
  return "Scan – " + f.string(from: date)
}
