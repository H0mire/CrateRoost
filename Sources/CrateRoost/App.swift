import RoostCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Catalog: ObservableObject {
  @Published var entries: [Entry] = []
  @Published var selection: String?
  @Published var error: String?
  @Published var running = false
  @Published var status = ""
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
  func run(_ operation: @escaping (Library, (String, Int64) -> Void) throws -> Void) {
    guard let library, !running else { return }
    running = true
    status = "Vorbereiten"
    Task {
      let task = Task.detached { () -> String? in
        var last = Date.distantPast
        var phase = ""
        var transferred: Int64 = 0
        do {
          try operation(library) { label, delta in
            if phase != label {
              phase = label
              transferred = 0
              last = .distantPast
            }
            transferred += delta
            if Date().timeIntervalSince(last) > 0.25 {
              last = Date()
              let text =
                label
                + (transferred > 0
                  ? " · " + ByteCountFormatter.string(fromByteCount: transferred, countStyle: .file)
                  : "")
              Task { @MainActor in self.status = text }
            }
          }
          return nil
        } catch { return error.localizedDescription }
      }
      worker = task
      let failure = await task.value
      worker = nil
      running = false
      do { try refresh() } catch { self.error = error.localizedDescription }
      if let failure { error = failure }
    }
  }
}

private let accent = Color(red: 0.15, green: 0.48, blue: 0.43)
struct Content: View {
  @ObservedObject var model: Catalog
  @State private var usage: String?
  @State private var action = 0
  @State private var place: Place = .externalDisk
  @State private var external = false
  @State private var confirm: URL?
  var body: some View {
    NavigationSplitView {
      List(selection: $model.selection) {
        Section("Pakete") {
          ForEach(model.entries) { e in
            Label(e.recipe.title, systemImage: e.active == nil ? "archivebox" : "shippingbox")
              .tag(e.id)
          }
        }
      }
      .navigationTitle("CrateRoost")
      .safeAreaInset(edge: .bottom) {
        Button(action: model.importRecipe) { Label("Rezept importieren", systemImage: "plus") }
          .buttonStyle(.borderless).padding().frame(maxWidth: .infinity, alignment: .leading)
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
              Text("Paketinhalt").font(.title3.bold())
              Spacer()
              if let usage, e.active != nil {
                Text(usage).foregroundStyle(.secondary).monospacedDigit()
              }
            }
            ForEach(Array((e.active ?? e.recipe.originals).enumerated()), id: \.offset) { _, path in
              Text(path.path).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                .lineLimit(nil)
            }
            if let note = e.recipe.scopeNote {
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
              HStack {
                ProgressView().controlSize(.small)
                Text(model.status).monospacedDigit()
              }.accessibilityElement(children: .combine)
            } else if e.needsRecovery {
              Button("Transfer fortsetzen") { model.run { try $0.resume(e.id, progress: $1) } }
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
                if e.recipe.externalInstall {
                  Picker("Laufwerk", selection: $external) {
                    Text("Ursprünglicher Pfad").tag(false)
                    Text("Externe Festplatte").tag(true)
                  }
                } else {
                  Label("Ursprünglicher Installationspfad", systemImage: "lock")
                }
                if external, e.recipe.externalInstall, let paths = e.recipe.externalFolders {
                  Menu("Zulässigen Installationsort wählen") {
                    ForEach(paths, id: \.self) { path in
                      Button(path) {
                        model.run {
                          try $0.restore(e.id, external: URL(fileURLWithPath: path), progress: $1)
                        }
                      }
                    }
                  }
                } else {
                  Button("Paket wiederherstellen") {
                    let target =
                      external && e.recipe.externalInstall ? model.folder(.externalDisk) : nil
                    if external && e.recipe.externalInstall && target == nil { return }
                    model.run { try $0.restore(e.id, external: target, progress: $1) }
                  }.buttonStyle(.borderedProminent)
                }
              } else {
                Text("Archivziel").font(.title3.bold())
                Picker("Speicherort", selection: $place) {
                  ForEach(e.recipe.archives, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                if let paths = e.recipe.archiveFolders?[place.rawValue] {
                  Menu("Zulässigen Archivordner wählen") {
                    ForEach(paths, id: \.self) { path in
                      Button(path) { confirm = URL(fileURLWithPath: path) }
                    }
                  }
                } else {
                  Button(
                    e.active == nil ? "Zielordner für das Archiv wählen …" : "Paket auslagern …"
                  ) { confirm = model.folder(place) }
                  .buttonStyle(.borderedProminent)
                }
              }
            }
          }.frame(maxWidth: 700, alignment: .leading).padding(36).frame(
            maxWidth: .infinity, alignment: .leading)
        }
        .task(id: e.active) {
          usage = nil
          guard let paths = e.active else { return }
          let size = await Task.detached(priority: .utility) { () -> Int64? in
            let tool = Process()
            let pipe = Pipe()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/du")
            tool.arguments = ["-skx"] + paths.map(\.path)
            tool.standardOutput = pipe
            tool.standardError = FileHandle.nullDevice
            guard (try? tool.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
              return nil
            }
            return text.split(separator: "\n").compactMap {
              $0.split(separator: "\t").first.flatMap { Int64($0) }
            }.reduce(0, +) * 1024
          }.value
          guard !Task.isCancelled, let size else { return }
          usage = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        }
        .onChange(of: e.id, initial: true) { _, _ in
          place = e.recipe.archives.first ?? .externalDisk
          external = false
          action = 0
        }
        .confirmationDialog(
          "Paket nach der Prüfung verschieben?",
          isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })
        ) {
          if let target = confirm {
            Button("Verschieben") {
              model.run { try $0.archive(e.id, directory: target, place: place, progress: $1) }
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
  @StateObject private var model = Catalog()
  var body: some Scene {
    Window("CrateRoost", id: "library") { Content(model: model) }
      .defaultSize(width: 940, height: 610)
  }
}
