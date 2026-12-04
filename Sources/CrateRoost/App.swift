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
      "Select a package folder in Documents, Projects, Datasets, or CrateRoost Packages."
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
    panel.prompt = "Choose Destination"
    panel.message = place.title
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    do {
      guard try Place.detect(url) == place else {
        throw RoostError("Choose a folder on the selected type of drive.")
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

let interfaceLocale = Locale(identifier: "en")
let dateStyle = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: interfaceLocale)

func formatBytes(_ value: Int64) -> String {
  value.formatted(.byteCount(style: .file).locale(interfaceLocale))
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
    panel.prompt = "Measure Size"
    panel.message = "Allow access to this folder to measure its size."
    guard panel.runModal() == .OK, let chosen = panel.url else { return }
    guard chosen.standardizedFileURL.path == url.standardizedFileURL.path else {
      model.error = "Select the folder shown."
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
              Text("Internal package size").font(.caption).foregroundStyle(.secondary)
              Spacer()
              Button(action: model.measureInventory) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).accessibilityLabel("Measure package sizes again")
                .disabled(model.measuring)
            }
            if model.measuring {
              Text("Measuring package sizes…").font(.callout)
            } else {
              Text(formatBytes(model.totals.measured)).font(.title2.bold()).monospacedDigit()
              Text(
                formatBytes(model.totals.eligible) + " across " + String(model.totals.eligibleCount)
                  + (model.totals.eligibleCount == 1 ? " checked package" : " checked packages")
              )
              .font(.caption)
              if model.totals.blockedCount > 0 {
                Text(String(model.totals.blockedCount) + " more blocked").font(.caption)
                  .foregroundStyle(.secondary)
              }
              if model.totals.incompleteCount > 0 {
                Text(String(model.totals.incompleteCount) + " partially measured").font(
                  .caption
                )
                .foregroundStyle(.secondary)
              }
            }
            Divider()
            Menu("Add Package") {
              Button("Add Folder as Package…", action: model.addDirectory)
              Button("Import Recipe…", action: model.importRecipe)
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
                ? "Interrupted transfer" : e.active == nil ? "Archived" : "Installed",
              systemImage: e.needsRecovery
                ? "arrow.clockwise" : e.active == nil ? "archivebox.fill" : "internaldrive.fill"
            )
            .foregroundStyle(accent).font(.headline)
            Text(e.recipe.title).font(.system(size: 36, weight: .medium, design: .serif))
              .textSelection(.enabled)
            Divider()
            HStack(alignment: .firstTextBaseline) {
              Text("Total package size").font(.title3.bold())
              Spacer()
              if let usage = model.sizes[e.id] {
                Text(formatBytes(usage.bytes)).foregroundStyle(.secondary).monospacedDigit()
              } else if let archive = e.archive {
                Text(formatBytes(archive.bytes) + " in archive").foregroundStyle(.secondary)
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
                Text("Including linked data")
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
                "Shared files will still occupy " + formatBytes(shared)
                  + " on the source drive.", systemImage: "link"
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
                DisclosureGroup("Related data") {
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
                            Text("Measured " + date.formatted(dateStyle))
                              .font(.caption2)
                          }
                          Button(
                            readingReferences.contains(item.url)
                              ? "Measuring size…" : "Measure Size…"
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
                "The selected folders will be restored together at their original paths."
              ).foregroundStyle(.secondary)
            } else if let note = e.recipe.scopeNote {
              Text(note).foregroundStyle(.secondary)
            } else if e.id.hasPrefix("unity-") {
              Text(
                "Includes the editor, Hub metadata, and all build modules in this version folder. Unity Hub and projects are managed separately."
              ).foregroundStyle(.secondary)
            }
            if let modules = e.recipe.modules, !modules.isEmpty {
              DisclosureGroup("Build modules (" + String(modules.count) + ")") {
                VStack(alignment: .leading, spacing: 5) {
                  ForEach(modules, id: \.self) { Text($0) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading)
              }
            }
            if let a = e.archive {
              VStack(alignment: .leading, spacing: 5) {
                Label(
                  "Archive · "
                    + ByteCountFormatter.string(fromByteCount: a.bytes, countStyle: .file),
                  systemImage: "archivebox")
                Text(a.folder.path).font(.caption).foregroundStyle(.secondary).textSelection(
                  .enabled)
              }
            }
            Divider()
            if model.running {
              Button("Cancel") { model.cancel() }.buttonStyle(.borderless)
              TransferStatus(meter: model.transfer)
            } else if e.needsRecovery {
              Button("Resume Transfer") { model.run { try $0.resume(e.id, reporting: $1) } }
                .buttonStyle(.borderedProminent)
              if e.canCancelRetirement {
                Button("Keep Installation") {
                  model.run { library, _ in try library.cancelRetirement(e.id) }
                }
              }
            } else {
              if e.active == nil {
                Picker("Action", selection: $action) {
                  Text("Restore").tag(0)
                  Text("Move Archive").tag(1)
                }.pickerStyle(.segmented)
              }
              if e.active == nil && action == 0 {
                Text("Install location").font(.title3.bold())
                if e.allowsExternalInstall {
                  Picker("Drive", selection: $external) {
                    Text("Original location").tag(false)
                    Text("External drive").tag(true)
                  }
                } else {
                  Label(
                    e.linkedInstallPaths == nil
                      ? "Original install location"
                      : "Previous install location on the drive containing the hard links",
                    systemImage: "lock")
                }
                if external, e.allowsExternalInstall, let paths = e.recipe.externalFolders {
                  Menu("Choose an Allowed Install Location") {
                    ForEach(paths, id: \.self) { path in
                      Button(path) {
                        model.run {
                          try $0.restore(e.id, external: URL(fileURLWithPath: path), reporting: $1)
                        }
                      }
                    }
                  }
                } else {
                  Button("Restore Package") {
                    let target =
                      external && e.allowsExternalInstall ? model.folder(.externalDisk) : nil
                    if external && e.allowsExternalInstall && target == nil { return }
                    model.run { try $0.restore(e.id, external: target, reporting: $1) }
                  }.buttonStyle(.borderedProminent)
                }
              } else {
                Text("Archive destination").font(.title3.bold())
                Picker("Location", selection: $place) {
                  ForEach(e.recipe.archives, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                let paths = e.recipe.archiveFolders?[place.rawValue]
                if place == .nas, let bookmark = nasFolder,
                  NASArchiveFolder.isAllowed(bookmark, folders: paths)
                {
                  if let path = NASArchiveFolder.displayPath(bookmark) {
                    Text(path).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                  }
                  Button(e.active == nil ? "Move Archive…" : "Offload Package…") {
                    do { confirm = try NASArchiveFolder.resolve(bookmark) } catch {
                      model.error = error.localizedDescription
                    }
                  }.buttonStyle(.borderedProminent).disabled(model.sizes[e.id]?.issue != nil)
                } else if let paths {
                  Menu("Choose an Allowed Archive Folder") {
                    ForEach(paths, id: \.self) { path in
                      Button(path) { confirm = URL(fileURLWithPath: path) }
                    }
                  }.disabled(model.sizes[e.id]?.issue != nil)
                } else {
                  Button(
                    e.active == nil ? "Choose Archive Destination…" : "Offload Package…"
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
          "Move the package after verification?",
          isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })
        ) {
          if let target = confirm {
            Button("Move") {
              model.run { try $0.archive(e.id, directory: target, place: place, reporting: $1) }
              confirm = nil
            }
          }
          Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
          Text(
            "Destination: \(confirm?.path ?? ""). The source will be removed after verification."
          )
        }
      } else {
        ContentUnavailableView {
          Label("No packages", systemImage: "shippingbox")
        } description: {
          Text(
            "CrateRoost detects supported installations at launch. To add another package, import a recipe."
          )
        }
      }
    }
    .tint(accent).frame(minWidth: 780, minHeight: 510)
    .alert(
      "CrateRoost",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("Close") { model.error = nil }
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
