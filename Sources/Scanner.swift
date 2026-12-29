import IOKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

let fm = FileManager.default
let folder = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(
  "Scans")
struct Failure: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}
struct Connection {
  let title: String, detail: String
  var report: String {
    "ScanSnapper 3.0 • " + ProcessInfo.processInfo.operatingSystemVersionString + "\n" + title
      + "\n" + detail
  }
  static func check() -> Connection {
    let found = USB.connected()
    guard let driver = Bundle.main.privateFrameworksURL, let resources = Bundle.main.resourcePath
    else {
      return Connection(
        title: "Missing driver",
        detail: "Copy the complete app from the disk image to Applications.")
    }
    let p = Process()
    let pipe = Pipe()
    p.executableURL = driver.appendingPathComponent("scanimage")
    p.environment = [
      "SANE_CONFIG_DIR": resources, "LD_LIBRARY_PATH": driver.path, "SANE_DEBUG_DLL": "4",
      "SANE_DEBUG_SANEI_USB": "4",
    ]
    p.arguments = ["-A", "--format=jpeg"]
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch {
      return Connection(
        title: "Driver could not start",
        detail: "Copy the complete app to Applications. " + error.localizedDescription)
    }
    let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    if log.contains("--source") && log.contains("--resolution") {
      return Connection(
        title: "Scanner ready",
        detail: "The USB driver opened the scanner. Load paper and start a scan.")
    }
    let summary =
      "USB: " + (found ? "iX500 detected" : "iX500 absent")
      + ". Driver exit \(p.terminationStatus)."
    if !log.contains("initialized backend") && !log.contains("is version") {
      return Connection(
        title: "Driver unavailable",
        detail: summary
          + " Quit the app and copy the entire app from the disk image into Applications.")
    }
    if !found {
      return Connection(
        title: "iX500 missing from USB",
        detail: summary
          + " Unlock the Mac. Plug the powered scanner directly into the Mac with a USB data cable or adapter. Choose Allow if prompted."
      )
    }
    let reason =
      log.localizedCaseInsensitiveContains("busy")
      ? "Device busy."
      : log.contains("LIBUSB_ERROR_ACCESS")
        ? "USB access denied." : "Driver could not open scanner."
    return Connection(
      title: "Check scanner access",
      detail: summary + " " + reason
        + " Quit older copies of iX500 Scan, ScanSnap Home and other scanning apps. Reconnect USB with the Mac unlocked, then check again."
    )
  }
}

struct Wireless: Equatable {
  var ip: String
  var password: String
  func run(_ action: String, dir: URL? = nil, options: [String] = []) throws -> String {
    let proc = Process()
    let inbox = Pipe()
    let output = Pipe()
    guard let directory = Bundle.main.privateFrameworksURL else {
      throw Failure(message: "Missing wireless driver.")
    }
    proc.executableURL = directory.appendingPathComponent("Wireless")
    proc.currentDirectoryURL = dir
    proc.standardInput = inbox
    proc.standardOutput = output
    proc.standardError = output
    proc.arguments = [action, ip] + options
    try proc.run()
    try? inbox.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8))
    try? inbox.fileHandleForWriting.close()
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else {
      throw Failure(message: text.isEmpty ? "Scanner not available." : text)
    }
    return text
  }
}

enum USB {
  static func connected() -> Bool {
    var iterator: io_iterator_t = 0
    guard
      IOServiceGetMatchingServices(
        kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS
    else { return false }
    defer { IOObjectRelease(iterator) }
    while true {
      let d = IOIteratorNext(iterator)
      if d == 0 { return false }
      defer { IOObjectRelease(d) }
      func value(_ key: String) -> Int {
        (IORegistryEntryCreateCFProperty(d, key as CFString, kCFAllocatorDefault, 0)?
          .takeRetainedValue() as? NSNumber)?.intValue ?? -1
      }
      if value("idVendor") == 0x04c5 && [0x132b, 0x13f3].contains(value("idProduct")) {
        return true
      }
    }
  }
}
struct Batch {
  var urls: [URL]
  var warning: String = ""
}
func grayPreview(_ image: CGImage) -> [UInt8] {
  var pixels = [UInt8](repeating: 255, count: 256 * 256)
  pixels.withUnsafeMutableBytes { b in
    let c = CGContext(
      data: b.baseAddress, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 256,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 256))
  }
  return pixels
}
func cleanPage(_ url: URL, crop: Bool, skip: Bool, gray: Bool, png: Bool, wireless: Bool) throws
  -> URL?
{
  if !wireless && !skip { return url }
  guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
    let original = CGImageSourceCreateImageAtIndex(src, 0, nil)
  else { throw Failure(message: "Incomplete page.") }
  let pixels = grayPreview(original)
  var left = 0
  var right = 255
  var top = 0
  var bottom = 255
  if wireless && crop {
    func light(_ x: Int, _ y: Int) -> Bool { pixels[y * 256 + x] > 135 }
    func col(_ x: Int) -> Bool {
      stride(from: 8, to: 248, by: 4).filter { light(x, $0) }.count > 10
    }
    func row(_ y: Int) -> Bool {
      stride(from: 8, to: 248, by: 4).filter { light($0, y) }.count > 10
    }
    while left < 100 && !col(left) { left += 1 }
    while right > 155 && !col(right) { right -= 1 }
    while top < 200 && !row(top) { top += 1 }
    while bottom > 55 && !row(bottom) { bottom -= 1 }
    if bottom - top < 20 || left == 100 || right == 155 || top == 200 || bottom == 55 {
      left = 0
      right = 255
      top = 0
      bottom = 255
    }
  }
  if skip {
    var dark = 0
    var total = 0
    var light = 0
    for y in (top + 4)...(bottom - 4) {
      for x in (left + 4)...(right - 4) {
        let v = pixels[y * 256 + x]
        total += 1
        if v < 166 { dark += 1 }
        if v > 205 { light += 1 }
      }
    }
    if dark < max(4, total / 4500) && light * 10 > total * 9 { return nil }
  }
  if !wireless { return url }
  let w = Double(original.width) / 256
  let h = Double(original.height) / 256
  let bounds = CGRect(
    x: Double(left) * w, y: Double(top) * h, width: Double(right - left + 1) * w,
    height: Double(bottom - top + 1) * h)
  let source = original.cropping(to: bounds) ?? original
  let cs = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
  guard
    let ctx = CGContext(
      data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
      space: cs, bitmapInfo: gray ? 0 : CGImageAlphaInfo.noneSkipLast.rawValue)
  else { throw Failure(message: "Unable to create image.") }
  ctx.translateBy(x: CGFloat(source.width), y: CGFloat(source.height))
  ctx.scaleBy(x: -1, y: -1)
  ctx.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
  let path = url.deletingLastPathComponent().appendingPathComponent(
    "page" + url.deletingPathExtension().lastPathComponent.dropFirst(4) + (png ? ".png" : ".jpg"))
  guard let img = ctx.makeImage(),
    let dst = CGImageDestinationCreateWithURL(
      path as CFURL, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil)
  else { throw Failure(message: "Cannot save page.") }
  CGImageDestinationAddImage(
    dst, img, [kCGImageDestinationLossyCompressionQuality: 0.96] as CFDictionary)
  guard CGImageDestinationFinalize(dst) else { throw Failure(message: "Could not write image.") }
  return path
}

struct Job {
  let network: Wireless?, skip: Bool
  let duplex: Bool, mode: String, dpi: Int, size: String, crop: Bool, format: String
  func run() throws -> Batch {
    let dir = drafts.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var warning = ""
    var usbLog = ""
    let png = format == "PNG"
    if let network {
      do {
        _ = try network.run("scan", dir: dir, options: [String(dpi), duplex ? "1" : "0", size])
      } catch { warning = error.localizedDescription }
    } else {
      let p = Process()
      guard let driver = Bundle.main.privateFrameworksURL, let resources = Bundle.main.resourcePath
      else { throw Failure(message: "Missing scanner resources.") }
      p.executableURL = driver.appendingPathComponent("scanimage")
      p.currentDirectoryURL = dir
      p.environment = ["SANE_CONFIG_DIR": resources, "LD_LIBRARY_PATH": driver.path]
      let w = size == "A4" ? "210" : "216"
      let h = size == "Letter" ? "279.4" : size == "Legal" ? "355.6" : size == "A4" ? "297" : "300"
      let options = [
        "--mode", mode, "--resolution", String(dpi), png ? "--format=png" : "--format=jpeg",
        png ? "--batch=page%06d.png" : "--batch=page%06d.jpg",
      ]
      p.arguments =
        [
          "--source", duplex ? "ADF Duplex" : "ADF Front", "--page-width", w, "--page-height", h,
          "-x", w, "-y", h, "--swcrop=" + (crop ? "yes" : "no"),
        ] + options
      let pipe = Pipe()
      p.standardError = pipe
      try p.run()
      let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      p.waitUntilExit()
      usbLog = log
      if p.terminationStatus != 0 && p.terminationStatus != 7 {
        warning = "Check the feeder. Review the saved pages before continuing."
      }
    }
    let paths = try fm.contentsOfDirectory(atPath: dir.path).filter {
      $0.hasPrefix(network == nil ? "page" : "wifi")
        && ($0.hasSuffix(".png") || $0.hasSuffix(".jpg"))
    }.sorted()
    if paths.isEmpty {
      try? fm.removeItem(at: dir)
      if usbLog.lowercased().contains("no sane") {
        throw Failure(message: "Quit other scanning apps, then click Check connection.")
      }
      if !usbLog.isEmpty && !usbLog.contains("out of documents") {
        throw Failure(message: String(usbLog.suffix(160)))
      }
      throw Failure(message: warning.isEmpty ? "Load paper and try again." : warning)
    }
    var kept = [URL]()
    var skipped = [URL]()
    for file in paths {
      let url = dir.appendingPathComponent(file)
      do {
        if let page = try autoreleasepool(invoking: {
          try cleanPage(
            url, crop: crop, skip: skip, gray: mode == "Gray", png: png, wireless: network != nil)
        }) {
          kept.append(page)
        } else {
          skipped.append(url)
        }
      } catch { warning = "A page was incomplete. Review the remaining pages." }
    }
    if kept.isEmpty && !skipped.isEmpty {
      for u in skipped {
        if let page = try cleanPage(
          u, crop: crop, skip: false, gray: mode == "Gray", png: png, wireless: network != nil)
        {
          kept.append(page)
        }
      }
      warning = "All pages appeared blank. Kept them for review."
    }
    guard !kept.isEmpty else {
      throw Failure(message: "No complete pages. Originals retained in " + dir.path)
    }
    return Batch(urls: kept, warning: warning)
  }
}
let drafts = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  .appendingPathComponent("iX500 Scan/Drafts")
