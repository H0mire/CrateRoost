import RoostCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Catalog: ObservableObject {
  @Published var entries: [Entry] = []
  @Published var selection: String?
  @Published var error: String?
  @Published var running = false
  @Published var transfer = TransferMeter()
  @Published var sizes: [String: PackageUsage] = [:]
  @Published var measuring = false
  @Published var totals = InventoryTotals([])
  private var inventoryTask: Task<Void, Never>?
  var library: Library?
  private var worker: Task<String?, Never>?
  func cancel() { worker?.cancel() }
  init() {
    do {
      let library = try Library()
      self.library = library
      let failures = try library.registerDiscovered(Recipe.installed())
      try refresh()
      if !failures.isEmpty { self.error = failures.joined(separator: "\n") }
    } catch { self.error = error.localizedDescription }
  }
  func refresh() throws {
    entries = try library?.entries() ?? []
    if selection == nil { selection = entries.first?.id }
    measureInventory()
  }

  func measureInventory() {
    inventoryTask?.cancel()
    let snapshot = entries.filter { $0.active != nil && !$0.needsRecovery }
    sizes = [:]
    measuring = true
    inventoryTask = Task {
      let scan = Task.detached(priority: .utility) {
        var result: [String: PackageUsage] = [:]
        for entry in snapshot {
          if Task.isCancelled { break }
          result[entry.id] = PackageUsage.measure(entry)
        }
        return result
      }
      let results = await withTaskCancellationHandler(
        operation: { await scan.value }, onCancel: { scan.cancel() })
      guard !Task.isCancelled else { return }
      totals = InventoryTotals(Array(results.values))
      sizes = results
      measuring = false
    }
  }

  func setSupport(_ path: URL, included: Bool, for id: String) {
    run { library, _ in try library.setSupport(path, included: included, for: id) }
  }

  func addDirectory() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.message =
      "Paketordner unter Dokumente, Projects, Datasets oder CrateRoost Packages auswählen."
    guard panel.runModal() == .OK, let url = panel.url, let library else { return }
    do {
      let recipe = Recipe(
        id: "folder-" + UUID().uuidString.lowercased(), title: url.lastPathComponent,
        components: [url.path], archives: [.externalDisk, .nas, .internalDisk],
        externalInstall: false, closeApps: [])
      try library.register(recipe)
      try refresh()
      selection = recipe.id
    } catch { self.error = error.localizedDescription }
  }
  func importRecipe() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    guard panel.runModal() == .OK, let url = panel.url, let library else { return }
    do {
      let recipe = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: url))
      try library.register(recipe)
      try refresh()
      selection = recipe.id
    } catch { self.error = error.localizedDescription }
  }
  func folder(_ place: Place) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = "Ziel auswählen"
    panel.message = place.title
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    do {
      guard try Place.detect(url) == place else {
        throw RoostError("Bitte einen Ordner auf dem ausgewählten Datenträgertyp wählen.")
      }
      return url
    } catch {
      self.error = error.localizedDescription
      return nil
    }
  }
  func run(_ operation: @escaping (Library, (TransferEvent) -> Void) throws -> Void) {
    guard let library, !running else { return }
    running = true
    transfer = TransferMeter()
    let (updates, continuation) = AsyncStream<TransferMeter>.makeStream(
      bufferingPolicy: .bufferingNewest(1))
    let task = Task.detached { () -> String? in
      defer { continuation.finish() }
      var meter = TransferMeter()
      var lastUpdate = -Double.infinity
      do {
        try operation(library) { event in
          let now = ProcessInfo.processInfo.systemUptime
          meter.record(event, at: now)
          if case .advance = event, now - lastUpdate < 0.25 { return }
          lastUpdate = now
          continuation.yield(meter)
        }
        return nil
      } catch { return error.localizedDescription }
    }
    worker = task
    Task {
      for await snapshot in updates { transfer = snapshot }
      let failure = await task.value
      worker = nil
      running = false
      do { try refresh() } catch { self.error = error.localizedDescription }
      if let failure { error = failure }
    }
  }
}

func formatBytes(_ value: Int64) -> String {
  ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
}

private let accent = Color(red: 0.15, green: 0.48, blue: 0.43)
struct Content: View {
  @Binding var nasFolder: Data?
  @ObservedObject var model: Catalog
  @State private var related: [RelatedDirectory] = []
  @State private var readingReferences: Set<URL> = []
  @State private var referenceSizes: [URL: ReferenceSize] = [:]
  private func measureReference(_ url: URL) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.directoryURL = url
    panel.prompt = "Größe messen"
    panel.message = "Zugriff auf diesen Ordner für die Größenmessung erlauben."
    guard panel.runModal() == .OK, let chosen = panel.url else { return }
    guard chosen.standardizedFileURL.path == url.standardizedFileURL.path else {
      model.error = "Bitte den angezeigten Ordner auswählen."
      return
    }
    readingReferences.insert(url)
    Task {
      defer { readingReferences.remove(url) }
      do {
        let measurement = try await Task.detached(priority: .utility) {
          try ReferenceSize.measure(chosen)
        }.value
        referenceSizes[url] = measurement
      } catch { model.error = error.localizedDescription }
    }
  }
  @State private var action = 0
  @State private var place: Place = .externalDisk
  @State private var external = false
  @State private var confirm: URL?
  var body: some View {
    NavigationSplitView {
      PackageList(model: model)
        .navigationTitle("CrateRoost")
        .safeAreaInset(edge: .bottom) {
          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text("Interne Paketgröße").font(.caption).foregroundStyle(.secondary)
              Spacer()
              Button(action: model.measureInventory) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).accessibilityLabel("Paketgrößen neu messen")
                .disabled(model.measuring)
            }
            if model.measuring {
              Text("Größen werden gemessen …").font(.callout)
            } else {
              Text(formatBytes(model.totals.measured)).font(.title2.bold()).monospacedDigit()
              Text(
                formatBytes(model.totals.eligible) + " aus " + String(model.totals.eligibleCount)
                  + " geprüften Paketen"
              )
              .font(.caption)
              if model.totals.blockedCount > 0 {
                Text(String(model.totals.blockedCount) + " weitere gesperrt").font(.caption)
                  .foregroundStyle(.secondary)
              }
              if model.totals.incompleteCount > 0 {
                Text(String(model.totals.incompleteCount) + " unvollständig gemessen").font(
                  .caption
                )
                .foregroundStyle(.secondary)
              }
            }
            Divider()
            Menu("Paket hinzufügen") {
              Button("Ordner als Paket …", action: model.addDirectory)
              Button("Rezept importieren …", action: model.importRecipe)
            }.menuStyle(.borderlessButton)
          }.padding().background(.bar)
        }
        .navigationSplitViewColumnWidth(min: 205, ideal: 235)
        .disabled(model.running || model.library == nil)
    } detail: {
      if let e = model.entries.first(where: { $0.id == model.selection }) {
        ScrollView {
          VStack(alignment: .leading, spacing: 22) {
            Label(
              e.needsRecovery
                ? "Unterbrochener Transfer" : e.active == nil ? "Archiviert" : "Installiert",
              systemImage: e.needsRecovery
                ? "arrow.clockwise" : e.active == nil ? "archivebox.fill" : "internaldrive.fill"
            )
            .foregroundStyle(accent).font(.headline)
            Text(e.recipe.title).font(.system(size: 36, weight: .medium, design: .serif))
              .textSelection(.enabled)
            Divider()
            HStack(alignment: .firstTextBaseline) {
              Text("Paketgröße gesamt").font(.title3.bold())
              Spacer()
              if let usage = model.sizes[e.id] {
                Text(formatBytes(usage.bytes)).foregroundStyle(.secondary).monospacedDigit()
              } else if let archive = e.archive {
                Text(formatBytes(archive.bytes) + " im Archiv").foregroundStyle(.secondary)
                  .monospacedDigit()
              } else if model.measuring {
                ProgressView().controlSize(.small)
              }
            }
            if let usage = model.sizes[e.id],
              let combined = usage.includingReferences(
                related.filter { !$0.selectable }.map {
                  ($0.url, referenceSizes[$0.url]?.bytes ?? $0.bytes)
                })
            {
              HStack {
                Text("Mit verknüpften Beständen")
                Spacer()
                Text(formatBytes(combined)).monospacedDigit()
              }.font(.callout).foregroundStyle(.secondary)
            }
            ForEach(
              Array((e.active ?? e.linkedInstallPaths ?? e.recipe.originals).enumerated()),
              id: \.offset
            ) { _, path in
              if let size = model.sizes[e.id]?.parts[path.path], e.recipe.components.count > 1 {
                Text(formatBytes(size.bytes)).font(.caption).foregroundStyle(.secondary)
              }
              Text(path.path).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                .lineLimit(nil)
            }
            if let shared = model.sizes[e.id]?.sharedFileBytes, shared > 0 {
              Label(
                "Gemeinsam verknüpfte Dateien belegen weiterhin " + formatBytes(shared)
                  + " auf dem Quellvolume.", systemImage: "link"
              )
              .font(.callout).foregroundStyle(.secondary)
            }
            if let issue = model.sizes[e.id]?.issue {
              Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
            if !model.running, e.active?.map(\.path) == e.recipe.originals.map(\.path),
              !e.needsRecovery
            {
              let selected = e.recipe.selectedSupport ?? []
              if !related.isEmpty || !selected.isEmpty {
                DisclosureGroup("Zugehörige Daten") {
                  VStack(alignment: .leading, spacing: 12) {
                    ForEach(selected, id: \.self) { path in
                      Toggle(
                        path,
                        isOn: Binding(
                          get: { true },
                          set: { _ in
                            model.setSupport(URL(fileURLWithPath: path), included: false, for: e.id)
                          }))
                    }
                    ForEach(related.filter { !selected.contains($0.url.path) }) { item in
                      VStack(alignment: .leading) {
                        if item.selectable {
                          Toggle(
                            item.url.lastPathComponent,
                            isOn: Binding(
                              get: { false },
                              set: { _ in
                                model.setSupport(item.url, included: true, for: e.id)
                              }))
                        } else {
                          Label(item.url.lastPathComponent, systemImage: "link")
                        }
                        Text(item.reason).font(.caption)
                        if let bytes = referenceSizes[item.url]?.bytes ?? item.bytes {
                          Text(formatBytes(bytes)).monospacedDigit().font(.caption)
                        }
                        if !item.selectable {
                          if let date = referenceSizes[item.url]?.date ?? item.measuredAt {
                            Text("Gemessen " + date.formatted(date: .abbreviated, time: .shortened))
                              .font(.caption2)
                          }
                          Button(
                            readingReferences.contains(item.url)
                              ? "Größe wird gemessen …" : "Größe messen …"
                          ) {
                            measureReference(item.url)
                          }.buttonStyle(.borderless).disabled(readingReferences.contains(item.url))
                        }
                        Text(item.url.path).font(.caption).foregroundStyle(.secondary)
                          .textSelection(.enabled)
                      }
                    }
                  }.padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
            if e.recipe.selectedSupport?.isEmpty == false {
              Text(
                "Die ausgewählten Zusatzordner werden gemeinsam am ursprünglichen Pfad wiederhergestellt."
              ).foregroundStyle(.secondary)
            } else if let note = e.recipe.scopeNote {
              Text(note).foregroundStyle(.secondary)
            } else if e.id.hasPrefix("unity-") {
              Text(
                "Editor, Hub-Metadaten und alle Build-Module im Versionsordner. Unity Hub und Projekte werden separat verwaltet."
              ).foregroundStyle(.secondary)
            }
            if let modules = e.recipe.modules, !modules.isEmpty {
              DisclosureGroup("Build-Module (" + String(modules.count) + ")") {
                VStack(alignment: .leading, spacing: 5) {
                  ForEach(modules, id: \.self) { Text($0) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading)
              }
            }
            if let a = e.archive {
              VStack(alignment: .leading, spacing: 5) {
                Label(
                  "Archiv · "
                    + ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file),
                  systemImage: "archivebox")
                Text(a.folder.path).font(.caption).foregroundStyle(.secondary).textSelection(
                  .enabled)
              }
            }
            Divider()
            if model.running {
              Button("Abbrechen") { model.cancel() }.buttonStyle(.borderless)
              TransferStatus(meter: model.transfer)
            } else if e.needsRecovery {
              Button("Transfer fortsetzen") { model.run { try $0.resume(e.id, reporting: $1) } }
                .buttonStyle(.borderedProminent)
              if e.canCancelRetirement {
                Button("Installation behalten") {
                  model.run { library, _ in try library.cancelRetirement(e.id) }
                }
              }
            } else {
              if e.active == nil {
                Picker("Vorgang", selection: $action) {
                  Text("Zurückholen").tag(0)
                  Text("Archiv verlegen").tag(1)
                }.pickerStyle(.segmented)
              }
              if e.active == nil && action == 0 {
                Text("Installationsort").font(.title3.bold())
                if e.allowsExternalInstall {
                  Picker("Laufwerk", selection: $external) {
                    Text("Ursprünglicher Pfad").tag(false)
                    Text("Externe Festplatte").tag(true)
                  }
                } else {
                  Label(
                    e.linkedInstallPaths == nil
                      ? "Ursprünglicher Installationspfad"
                      : "Bisheriger Installationspfad auf dem Hardlink-Volume", systemImage: "lock")
                }
                if external, e.allowsExternalInstall, let paths = e.recipe.externalFolders {
                  Menu("Zulässigen Installationsort wählen") {
                    ForEach(paths, id: \.self) { path in
                      Button(path) {
                        model.run {
                          try $0.restore(e.id, external: URL(fileURLWithPath: path), reporting: $1)
                        }
                      }
                    }
                  }
                } else {
                  Button("Paket wiederherstellen") {
                    let target =
                      external && e.allowsExternalInstall ? model.folder(.externalDisk) : nil
                    if external && e.allowsExternalInstall && target == nil { return }
                    model.run { try $0.restore(e.id, external: target, reporting: $1) }
                  }.buttonStyle(.borderedProminent)
                }
              } else {
                Text("Archivziel").font(.title3.bold())
                Picker("Speicherort", selection: $place) {
                  ForEach(e.recipe.archives, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                let paths = e.recipe.archiveFolders?[place.rawValue]
                if place == .nas, let bookmark = nasFolder,
                  NASArchiveFolder.isAllowed(bookmark, folders: paths)
                {
                  if let path = NASArchiveFolder.displayPath(bookmark) {
                    Text(path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                  }
                  Button(e.active == nil ? "Archiv verlegen …" : "Paket auslagern …") {
                    do { confirm = try NASArchiveFolder.resolve(bookmark) } catch {
                      model.error = error.localizedDescription
                    }
                  }.buttonStyle(.borderedProminent).disabled(model.sizes[e.id]?.issue != nil)
                } else if let paths {
                  Menu("Zulässigen Archivordner wählen") {
                    ForEach(paths, id: \.self) { path in
                      Button(path) { confirm = URL(fileURLWithPath: path) }
                    }
                  }.disabled(model.sizes[e.id]?.issue != nil)
                } else {
                  Button(
                    e.active == nil ? "Zielordner für das Archiv wählen …" : "Paket auslagern …"
                  ) { confirm = model.folder(place) }
                  .buttonStyle(.borderedProminent)
                  .disabled(model.sizes[e.id]?.issue != nil)
                }
              }
            }
          }.frame(maxWidth: 700, alignment: .leading).padding(36).frame(
            maxWidth: .infinity, alignment: .leading)
        }
        .task(id: e.active) {
          related = []
          guard e.active != nil, !e.needsRecovery else { return }
          let reserved = model.entries.filter { $0.id != e.id }.flatMap { $0.recipe.originals }
          let data = await Task.detached(priority: .utility) {
            e.recipe.relatedData(reserved: reserved)
          }.value
          guard !Task.isCancelled else { return }
          related = data
        }
        .onChange(of: e.id, initial: true) { _, _ in
          place =
            nasFolder != nil && e.recipe.archives.contains(.nas)
            ? .nas : e.recipe.archives.first ?? .externalDisk
          external = false
          action = 0
        }
        .onChange(of: nasFolder) { _, folder in
          if folder != nil, e.recipe.archives.contains(.nas) { place = .nas }
        }
        .confirmationDialog(
          "Paket nach der Prüfung verschieben?",
          isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })
        ) {
          if let target = confirm {
            Button("Verschieben") {
              model.run { try $0.archive(e.id, directory: target, place: place, reporting: $1) }
              confirm = nil
            }
          }
          Button("Abbrechen", role: .cancel) { confirm = nil }
        } message: {
          Text(
            "Ziel: \(confirm?.path ?? ""). Nach erfolgreicher Prüfung wird die bisherige Quelle entfernt."
          )
        }
      } else {
        ContentUnavailableView {
          Label("Keine Pakete", systemImage: "shippingbox")
        } description: {
          Text(
            "Unterstützte Installationen werden beim Start erkannt. Für weitere Pakete kannst du ein Rezept importieren."
          )
        }
      }
    }
    .tint(accent).frame(minWidth: 780, minHeight: 510)
    .alert(
      "CrateRoost",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("Schließen") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
  }
}

@main struct CrateRoostApp: App {
  @AppStorage("nasArchiveFolder") private var nasFolder: Data?
  @StateObject private var model = Catalog()
  var body: some Scene {
    Window("CrateRoost", id: "library") { Content(nasFolder: $nasFolder, model: model) }
      .defaultSize(width: 940, height: 610)
    Settings { ArchiveSettings(nasFolder: $nasFolder) }
  }
}
