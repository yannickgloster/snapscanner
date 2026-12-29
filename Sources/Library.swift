import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct Library: View {
  @AppStorage("route") var route = "USB"
  @AppStorage("scannerAddress") var address = ""
  @AppStorage("skipBlank") var skipBlank = false
  @State var secret = ""
  @State var setup = false
  @State var candidate = ""
  @State var entered = ""
  @State var searching = false
  @State var networkNote = ""
  @State var usbPresent = USB.connected()
  var wireless: Wireless? {
    if route == "USB" || (route == "Auto" && usbPresent) { return nil }
    return Wireless(ip: address, password: secret)
  }
  func synchronize() {
    listener.network = wireless
    listener.set(listen)
  }
  @StateObject var listener = ButtonListener()
  @State var presented = false
  @State var choosing = false
  var listen: Bool {
    presented && !setup && !busy && !checking && !choosing && !showConnection && !discard
      && !rotating && (pending.isEmpty || (combine && format == "PDF"))
  }
  func pressed() {
    guard listen, NSApp.modalWindow == nil else {
      listener.set(listen)
      return
    }
    NSApp.activate(ignoringOtherApps: true)
    if let window = NSApp.windows.first(where: { $0.title == "ScanSnapper" }) {
      window.deminiaturize(nil)
      window.makeKeyAndOrderFront(nil)
    }
    scan()
  }

  @State var preview = PreviewLink()
  @State var rotating = false
  func rotate(_ url: URL, all: Bool = false) {
    guard !rotating, let view = preview.view, let doc = view.document, doc.documentURL == url,
      let page = view.currentPage
    else { return }
    let index = doc.index(for: page)
    rotating = true
    Task {
      do {
        try await Task.detached { try rotatePDF(url, index: index, all: all) }.value
        if view.document?.documentURL == url, let updated = PDFDocument(url: url),
          let target = updated.page(at: index)
        {
          view.document = updated
          view.autoScales = true
          view.go(to: target)
        }
        failed = false
        message = all ? "All pages rotated and saved" : "Page \(index+1) rotated and saved"
      } catch {
        failed = true
        message = error.localizedDescription
      }
      rotating = false
    }
  }
  @AppStorage("duplex") var duplex = false
  @AppStorage("dpi") var dpi = 300
  @AppStorage("mode") var mode = "Color"
  @AppStorage("size") var size = "Auto"
  @AppStorage("crop") var crop = true
  @State var files = [URL]()
  @State var selected: URL?
  @State var query = ""
  @State var busy = false
  @State var message = ""
  @State var failed = false
  var filtered: [URL] {
    files.filter {
      query.isEmpty || displayName($0).localizedCaseInsensitiveContains(query)
        || $0.lastPathComponent.localizedCaseInsensitiveContains(query)
    }
  }
  @State var dates = [URL: Date]()
  @State var generation = 0
  func refresh(show: URL? = nil) {
    generation += 1
    let current = generation
    Task {
      do {
        let result = try await Task.detached {
          try fm.createDirectory(at: folder, withIntermediateDirectories: true)
          let urls = try fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles)
          let extra = (UserDefaults.standard.stringArray(forKey: "saved") ?? []).map {
            URL(fileURLWithPath: $0)
          }.filter { fm.fileExists(atPath: $0.path) }
          return Dictionary(
            uniqueKeysWithValues: Set((urls + extra).map { $0.standardizedFileURL }).filter {
              ["pdf", "jpg", "jpeg", "png"].contains($0.pathExtension.lowercased())
            }.map {
              (
                $0,
                (try? $0.resourceValues(forKeys: [.contentModificationDateKey])
                  .contentModificationDate) ?? Date.distantPast
              )
            })
        }.value
        guard generation == current else { return }
        dates = result
        files = result.keys.sorted { date($0) > date($1) }
        if let u = show {
          selected = u
          reveal = u
        } else if !files.contains(where: { $0 == selected }) {
          selected = files.first
        }
      } catch {
        failed = true
        message = error.localizedDescription
      }
    }
  }
  func date(_ url: URL) -> Date { dates[url] ?? .distantPast }
  @AppStorage("format") var format = "PDF"
  @AppStorage("recognize") var ocr = true
  @AppStorage("destination") var path = ""
  @AppStorage("combine") var combine = false
  @AppStorage("askAfterScan") var askAfterScan = true
  @AppStorage("draftName") var name = ""
  @State var pending = [URL]()
  @State var discard = false
  var destination: URL { path.isEmpty ? folder : URL(fileURLWithPath: path, isDirectory: true) }
  func choose() {
    choosing = true
    defer { choosing = false }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "Choose Folder"
    panel.directoryURL = destination
    if panel.runModal() == .OK, let u = panel.url { path = u.path }
  }
  func record() {
    UserDefaults.standard.set(pending.map { $0.path }, forKey: "pages")
  }
  func clear() {
    let dirs = Set(pending.map { $0.deletingLastPathComponent() })
    pending = []
    record()
    for dir in dirs
    where dir.deletingLastPathComponent().standardizedFileURL.path
      == drafts.standardizedFileURL.path && UUID(uuidString: dir.lastPathComponent) != nil
    { try? fm.removeItem(at: dir) }
  }
  func addFiles() {
    choosing = true
    defer { choosing = false }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.pdf, .jpeg, .png]
    panel.allowsMultipleSelection = true
    panel.prompt = "Append"
    if panel.runModal() == .OK {
      pending += panel.urls
      record()
      message = ""
      failed = false
    }
  }
  func scan() {
    guard !busy && !checking else { return }
    busy = true
    failed = false
    message = "Scanning…"
    let job = Job(
      network: wireless, skip: skipBlank, duplex: duplex, mode: mode, dpi: dpi, size: size,
      crop: crop, format: format)
    Task {
      do {
        await listener.pauseAndWait()
        let pages = try await Task.detached { try job.run() }.value
        pending += pages.urls
        record()
        busy = false
        message = pages.warning
        if !pages.warning.isEmpty {
          failed = true
          return
        }
        if !combine || format != "PDF" { save() }
      } catch {
        failed = true
        message = error.localizedDescription
        busy = false
      }
    }
  }
  func save() {
    guard !pending.isEmpty, !busy else { return }
    var choice: URL?
    if askAfterScan {
      choosing = true
      defer { choosing = false }
      let panel = NSSavePanel()
      panel.title = "Save Scan"
      panel.prompt = "Save"
      panel.canCreateDirectories = true
      panel.allowedContentTypes = [format == "PDF" ? .pdf : format == "PNG" ? .png : .jpeg]
      panel.isExtensionHidden = false
      panel.directoryURL = destination
      let base = name.isEmpty ? friendly(Date()) : name
      panel.nameFieldStringValue = base + "." + format.lowercased()
      panel.message =
        format != "PDF" && pending.count > 1
        ? "Choose a name and folder for \(pending.count) images. Pages are numbered -001, -002 and so on."
        : "Choose a filename and folder for your scan."
      NSApp.activate(ignoringOtherApps: true)
      guard panel.runModal() == .OK, let url = panel.url else {
        failed = false
        message = "Scan kept. Click Save to choose a name and folder."
        return
      }
      choice = url
      path = url.deletingLastPathComponent().path
      name = url.deletingPathExtension().lastPathComponent
    }
    busy = true
    failed = false
    message = ocr && format == "PDF" ? "Recognizing text…" : "Saving…"
    let job = Export(
      chosen: choice, files: pending,
      destination: choice?.deletingLastPathComponent() ?? destination, name: name, format: format,
      ocr: ocr && format == "PDF", dpi: dpi)
    Task {
      do {
        let urls = try await Task.detached { try job.run() }.value
        let previous = UserDefaults.standard.stringArray(forKey: "saved") ?? []
        UserDefaults.standard.set(Array(Set(previous + urls.map { $0.path })), forKey: "saved")
        clear()
        query = ""
        name = ""
        refresh(show: urls.first)
        if job.ocr, let u = urls.first, let verified = PDFDocument(url: u) {
          let empty = (0..<verified.pageCount).filter {
            (verified.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
              .isEmpty
          }
          if !empty.isEmpty {
            message =
              "PDF saved. No text recognized on page" + (empty.count == 1 ? " " : "s ")
              + empty.map { String($0 + 1) }.joined(separator: ", ") + "."
          } else {
            message = "Saved searchable PDF"
          }
        } else {
          message =
            urls.count == 1 ? "Saved " + urls[0].lastPathComponent : "Saved \(urls.count) images"
        }
      } catch {
        failed = true
        message = error.localizedDescription
      }
      busy = false
    }
  }
  func footer<C: View>(@ViewBuilder content: () -> C) -> some View {
    HStack(spacing: 10) { content() }
      .padding(.horizontal, 16).frame(maxWidth: .infinity).frame(height: 56)
      .background(Color(nsColor: .windowBackgroundColor))
      .overlay(alignment: .top) { Divider() }
  }
  func displayName(_ url: URL) -> String {
    let text = url.deletingPathExtension().lastPathComponent
    guard text.hasPrefix("Scan ") else { return text }
    let parser = DateFormatter()
    parser.locale = Locale(identifier: "en_US_POSIX")
    for pattern in ["yyyy-MM-dd'T'HH-mm-ss'Z'", "yyyy-MM-dd HH.mm.ss"] {
      parser.dateFormat = pattern
      parser.timeZone = pattern.contains("Z") ? TimeZone(secondsFromGMT: 0) : TimeZone.current
      if let date = parser.date(from: String(text.dropFirst(5))) { return friendly(date) }
    }
    return text
  }
  @ViewBuilder func actions(_ u: URL) -> some View {
    Button("Open") { NSWorkspace.shared.open(u) }
    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    Divider()
    Button("Copy File") { copyFile(u) }
    Button("Copy Filename") { copyString(u.lastPathComponent) }
    Button("Copy Path") { copyString(u.path) }
    if u.pathExtension.lowercased() != "pdf" {
      Button("Copy Image") {
        if let image = NSImage(contentsOf: u) {
          let p = NSPasteboard.general
          p.clearContents()
          p.writeObjects([image])
        }
      }
    }
  }
  @State var reveal: URL?
  var sidebar: some View {
    VStack(spacing: 0) {
      HStack {
        Text("History").font(.title2.bold())
        Spacer()
      }.padding(.top, 18).padding(.horizontal, 16)
      TextField("Search scans", text: $query).textFieldStyle(.roundedBorder).padding(
        .horizontal, 16
      ).padding(.vertical, 12)
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 4) {
            ForEach(filtered, id: \.self) { url in
              let active = selected == url
              Button {
                selected = url
              } label: {
                HStack(spacing: 10) {
                  Image(
                    systemName: url.pathExtension.lowercased() == "pdf" ? "doc.richtext" : "photo"
                  ).font(.title2).frame(width: 22).foregroundStyle(
                    active ? Color.white : Color.accentColor)
                  VStack(alignment: .leading, spacing: 4) {
                    Text(displayName(url)).font(.body.weight(.medium)).lineLimit(2).fixedSize(
                      horizontal: false, vertical: true)
                    Text(
                      url.pathExtension.uppercased() + "  ·  "
                        + date(url).formatted(date: .abbreviated, time: .shortened)
                    ).font(.caption).foregroundStyle(
                      active ? Color.white.opacity(0.87) : Color.secondary)
                  }
                  Spacer(minLength: 0)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(
                  Rectangle()
                )
                .foregroundStyle(active ? Color.white : Color.primary)
                .background(
                  active ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 9))
              }.buttonStyle(.plain).id(url).help(url.lastPathComponent).contextMenu { actions(url) }
            }
          }.padding(.horizontal, 10).padding(.vertical, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
          .onChange(of: reveal) { _, u in
            if let u {
              DispatchQueue.main.async {
                proxy.scrollTo(u, anchor: .top)
                reveal = nil
              }
            }
          }
          .onChange(of: query) { _, _ in
            if let u = filtered.first { proxy.scrollTo(u, anchor: .top) }
          }
          .overlay {
            if filtered.isEmpty {
              Text(query.isEmpty ? "No scans yet" : "No matching scans").foregroundStyle(.secondary)
            }
          }
      }
      footer {
        Text(files.count == 1 ? "1 file" : "\(files.count) files").font(.callout).foregroundStyle(
          .secondary)
        Spacer()
        Button {
          refresh()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.help("Refresh history")
        Button {
          NSWorkspace.shared.open(destination)
        } label: {
          Image(systemName: "folder")
        }.help("Open save folder")
      }.buttonStyle(.borderless).foregroundStyle(.secondary)
    }.frame(minWidth: 230, idealWidth: 265, maxWidth: 330)
  }
  @State var checking = false
  @State var connection: Connection?
  @State var showConnection = false
  func diagnose() {
    guard !checking && !busy else { return }
    checking = true
    Task {
      await listener.pauseAndWait()
      if let wifi = wireless {
        do {
          let result = try await Task.detached { try wifi.run("check") }.value
          connection = Connection(
            title: "Wi-Fi connected",
            detail: wifi.ip + " • " + (result == "empty" ? "Load paper" : "Ready"))
        } catch {
          connection = Connection(title: "Wi-Fi unavailable", detail: error.localizedDescription)
        }
      } else {
        connection = await Task.detached { Connection.check() }.value
      }
      checking = false
      showConnection = true
    }
  }
  var settings: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 13) {
          HStack {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
            VStack(alignment: .leading) {
              Text("ScanSnap iX500").font(.headline)
              Button(checking ? "Checking…" : "Check connection", action: diagnose).buttonStyle(
                .link
              ).disabled(checking)
            }
          }
          Divider()
          Picker("Connection", selection: $route) {
            Text("Auto").tag("Auto")
            Text("USB").tag("USB")
            Text("Wi-Fi").tag("Wi-Fi")
          }.labelsHidden().pickerStyle(.segmented).disabled(checking)
          HStack {
            Label(listener.status, systemImage: wireless == nil ? "cable.connector" : "wifi").font(
              .callout
            ).foregroundStyle(listener.status == "Ready" ? Color.green : Color.secondary)
            Spacer()
            Button("Wi-Fi…") {
              candidate = address
              entered = secret
              networkNote = ""
              setup = true
            }.disabled(checking)
          }
          if let wifi = wireless, !wifi.ip.isEmpty {
            Text(wifi.ip).font(.caption).foregroundStyle(.secondary)
          }
          Divider()
          Text("Scan settings").font(.headline)
          Picker("Sides", selection: $duplex) {
            Text("One side").tag(false)
            Text("Both sides").tag(true)
          }.labelsHidden().pickerStyle(.segmented)
          Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
              Text("Color")
              Picker("Color", selection: $mode) {
                Text("Color").tag("Color")
                Text("Grayscale").tag("Gray")
              }.labelsHidden()
            }
            GridRow {
              Text("Quality")
              Picker("Quality", selection: $dpi) {
                ForEach([150, 200, 300, 600], id: \.self) { Text("\($0) dpi").tag($0) }
              }.labelsHidden().disabled(!pending.isEmpty)
            }
            GridRow {
              Text("Paper")
              Picker("Paper", selection: $size) {
                Text("Letter / A4").tag("Auto")
                ForEach(["A4", "Letter", "Legal"], id: \.self) { Text($0).tag($0) }
              }.labelsHidden()
            }
          }
          Toggle("Crop edges", isOn: $crop)
          Toggle("Skip blank pages", isOn: $skipBlank)
          Divider()
          Text("Output").font(.headline)
          Picker("Format", selection: $format) {
            ForEach(["PDF", "JPG", "PNG"], id: \.self) { Text($0).tag($0) }
          }.labelsHidden().pickerStyle(.segmented).disabled(!pending.isEmpty)
          Toggle("Ask where to save after scanning", isOn: $askAfterScan)
          if !askAfterScan {
            HStack {
              TextField("Automatic filename", text: $name).textFieldStyle(.roundedBorder)
              Text("." + format.lowercased()).foregroundStyle(.secondary)
            }
            HStack {
              Button(action: choose) {
                Label(destination.lastPathComponent, systemImage: "folder").lineLimit(1)
                  .truncationMode(.middle)
              }.buttonStyle(.link).help(destination.path)
              Spacer()
              Menu {
                Button("Choose folder…", action: choose)
                Button("Use Documents/Scans") { path = "" }
              } label: {
                Image(systemName: "ellipsis.circle")
              }.menuStyle(.borderlessButton).fixedSize()
            }
          }
          if format == "PDF" { Toggle("Searchable text (OCR)", isOn: $ocr) }
          if format == "PDF" {
            Toggle("Combine batches into one PDF", isOn: $combine).disabled(!pending.isEmpty)
            if combine { Button("Add PDFs or images…", action: addFiles) }
          } else {
            Text("One image per page, numbered in order.").font(.caption).foregroundStyle(
              .secondary)
          }
          if !pending.isEmpty {
            Divider()
            HStack {
              Text("\(pending.count) queued").font(.headline)
              Spacer()
              Button("Clear…") { discard = true }
            }
            ForEach(Array(pending.enumerated()), id: \.offset) { idx, u in
              HStack {
                Text("\(idx+1). " + u.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button {
                  pending.swapAt(idx, idx - 1)
                  record()
                } label: {
                  Image(systemName: "arrow.up")
                }.disabled(idx == 0).help("Move up")
              }.font(.caption)
            }
          }
        }.padding(18).disabled(busy)
      }
      if !message.isEmpty {
        HStack {
          if busy { ProgressView().controlSize(.small) }
          Text(message).font(.callout).foregroundStyle(failed ? Color.orange : Color.secondary)
            .lineLimit(4).textSelection(.enabled)
        }.padding(8)
      }
      footer {
        if !pending.isEmpty {
          if combine && format == "PDF" { Button("Scan more", action: scan) }
          Button("Save " + format + (askAfterScan ? "…" : ""), action: save).buttonStyle(
            .borderedProminent
          ).keyboardShortcut("s")
        } else {
          Button(action: scan) {
            Label(
              combine && format == "PDF" ? "Scan first batch" : "Scan to " + format,
              systemImage: "scanner"
            ).frame(maxWidth: .infinity)
          }.buttonStyle(.borderedProminent).keyboardShortcut("s")
        }
      }.controlSize(.large).disabled(busy || (pending.isEmpty && listener.status == "Load paper"))
    }.disabled(checking).frame(width: 294)
      .alert(connection?.title ?? "USB", isPresented: $showConnection) {
        Button("Copy Report") { copyString(connection?.report ?? "") }
        Button("OK", role: .cancel) {}
      } message: {
        Text(connection?.detail ?? "")
      }
      .confirmationDialog(
        "Clear queued pages? Unsaved scans will be discarded. Imported originals stay in place.",
        isPresented: $discard, titleVisibility: .visible
      ) {
        Button("Clear queue", role: .destructive) {
          clear()
          message = ""
        }
      }
  }
  var body: some View {
    HSplitView {
      sidebar
      VStack(spacing: 0) {
        if let url = selected {
          if url.pathExtension.lowercased() == "pdf" {
            PreviewPane(link: preview, url: url)
          } else if let img = NSImage(contentsOf: url) {
            Image(nsImage: img).resizable().scaledToFit().frame(
              maxWidth: .infinity, maxHeight: .infinity
            ).padding(8).background(Color(nsColor: .windowBackgroundColor)).contentShape(
              Rectangle()
            ).contextMenu { actions(url) }
          }
          footer {
            Text(displayName(url) + "." + url.pathExtension).contextMenu { actions(url) }.font(
              .callout
            ).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(
              url.lastPathComponent)
            Spacer(minLength: 0)
            if url.pathExtension.lowercased() == "pdf" {
              Menu {
                Button("Rotate current page 90° clockwise") { rotate(url) }
                Button("Rotate all pages 90° clockwise") { rotate(url, all: true) }
              } label: {
                Image(systemName: "rotate.right")
              } primaryAction: {
                rotate(url)
              }
              .fixedSize().disabled(rotating || busy).accessibilityLabel("Rotate PDF").help(
                "Rotate current page clockwise and save. Use the menu for all pages.")
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Open") { NSWorkspace.shared.open(url) }
          }
        } else {
          ContentUnavailableView(
            "No scans yet", systemImage: "doc.viewfinder",
            description: Text("Scan a document to preview it here."))
        }
      }.frame(minWidth: 390, maxWidth: .infinity, maxHeight: .infinity)
      settings
    }.background(Color(nsColor: .windowBackgroundColor)).frame(minHeight: 570).onDisappear {
      presented = false
      listener.set(false)
    }
    .sheet(isPresented: $setup) { connectionSheet }
    .onChange(of: listen) { _, _ in synchronize() }
    .onChange(of: wireless) { _, _ in
      listener.set(false)
      synchronize()
    }
    .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
      if !busy && route == "Auto" { usbPresent = USB.connected() }
    }
    .onChange(of: listener.presses) { _, _ in pressed() }
    .onAppear {
      do { secret = try ScannerKeychain.read(address) } catch {
        message = error.localizedDescription
        failed = true
        route = "USB"
      }
      presented = true
      usbPresent = USB.connected()
      pending = (UserDefaults.standard.stringArray(forKey: "pages") ?? []).map {
        URL(fileURLWithPath: $0)
      }
      refresh()
    }.onReceive(
      NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    ) { _ in refresh() }
  }
}
