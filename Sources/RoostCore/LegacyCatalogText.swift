import Foundation

// Older library entries contain the catalogue copy that was current at registration.
// Only replace exact generated values. User titles, paths and archive receipts remain intact.
extension Recipe {
  mutating func translateLegacyCatalogText() {
    guard let path = components.first else { return }
    if let app = Self.appCatalog.first(where: { $0.bundleID.lowercased() == id }),
      path == "/Applications/" + app.filename,
      scopeNote
        == (Self.legacyAppNotes[id] ?? "Programmpaket mit seinen eingebetteten Komponenten.")
    {
      scopeNote = app.scope
      return
    }

    guard id.hasPrefix("data-"), id == DataCatalog.identifier(for: path) else { return }
    let parent = (path as NSString).deletingLastPathComponent
    guard
      let rule = (DataCatalog.rules + DataCatalog.homebrewRules).first(where: {
        $0.children ? parent == $0.path : path == $0.path
      })
    else { return }
    let suffix = rule.children ? " · " + (path as NSString).lastPathComponent : ""
    if let oldName = Self.legacyDataNames[rule.name], title == oldName + suffix {
      title = rule.name + suffix
    }
    guard let note = scopeNote else { return }
    let markers = rule.markers
    if note == "Eigenständiges Datenpaket. Erkannt an " + markers.joined(separator: " und ")
      + ". Rückkehr an den ursprünglichen Pfad."
    {
      scopeNote = rule.scopeNote
    } else if rule.path == "~/.lmstudio/extensions/backends",
      note
        == "Installierte Backends einschließlich ihrer gemeinsam genutzten MLX-, Python- und Torch-Laufzeitpakete. LM Studio und lokale Inferenzserver vor dem Auslagern beenden."
    {
      scopeNote = rule.scopeNote
    } else if rule.path == "~/Library/Android/sdk",
      note
        == "Gemeinsam nutzbares SDK für Android Studio, Unity und Kommandozeilen-Builds. Projekte können es über ihren konfigurierten SDK-Pfad verwenden."
    {
      scopeNote = rule.scopeNote
    } else if rule.path.contains("/Cellar/") {
      let oldBase =
        "Installierter Homebrew-Keg am festen Versionspfad. Verlinkte Befehle und abhängige Programme benötigen ihn. Vor dem Auslagern alle Nutzer beenden. Eine Neuinstallation oder Aktualisierung kann den Rückkehrpfad belegen."
      let oldList = oldBase + " Laut lokalen Installationsbelegen verwendet von "
      if note == oldBase || note.hasPrefix(oldList) {
        scopeNote = rule.scopeNote
        if note.hasPrefix(oldList) {
          scopeNote? += DataCatalog.Rule.dependentsPrefix + note.dropFirst(oldList.count)
        }
      }
    }
  }

  private static let legacyAppNotes = [
    "com.google.android.studio":
      "IDE mit eingebetteter Java-Laufzeit und mitgelieferten Plugins. Separat installierte Android-SDKs, Emulatoren und Projekte bleiben lokal.",
    "org.slicer.slicer":
      "Slicer mit allen im App-Bundle installierten Modulen und Erweiterungen. Extern gespeicherte Bilddaten und Szenen bleiben lokal.",
    "org.gimp.gimp":
      "Bildeditor mit mitgelieferten Bibliotheken und Werkzeugen. Persönliche Pinsel, Benutzer-Plug-ins und Bilddateien außerhalb der App bleiben lokal.",
    "com.obsproject.obs-studio":
      "OBS mit eingebetteten Plug-ins und Frameworks. Separat gespeicherte Profile, Szenensammlungen und Aufnahmen bleiben lokal.",
    "org.videolan.vlc":
      "Player mit Codecs und mitgelieferten Plug-ins. Medien und persönliche Einstellungen bleiben lokal.",
    "com.colliderli.iina":
      "Player mit eingebetteten Wiedergabebibliotheken. Medien, Benutzer-Plug-ins und persönliche Einstellungen bleiben lokal.",
  ]

  private static let legacyDataNames = [
    "CrossOver bottle": "CrossOver-Bottle",
    "Claude · Virtual machine": "Claude · Virtuelle Maschine",
    "GameHub · Wine environments": "GameHub · Wine-Umgebungen",
    "AnythingLLM · Models": "AnythingLLM · Modelle",
    "FluidAudio model": "FluidAudio-Modell",
    "Cursor · Agent runtime": "Cursor · Agent-Laufzeit",
    "Ollama · Models": "Ollama · Modelle",
    "LM Studio · Inference runtimes and libraries":
      "LM Studio · Inferenzlaufzeiten und Bibliotheken",
    "Rust toolchain": "Rust-Toolchain",
    "Conda environment": "Conda-Umgebung",
    "Claude Code · VM runtime": "Claude Code · VM-Laufzeit",
    "Python · User packages": "Python · Benutzerpakete",
    "Android SDK · Shared installation": "Android SDK · Gemeinsame Installation",
    "Docker · Virtual disk": "Docker · Virtueller Datenträger",
    "ComfyUI · Python environment": "ComfyUI · Python-Umgebung",
    "ComfyUI · Project environment": "ComfyUI · Projektumgebung",
    "Hermes · Python environment": "Hermes · Python-Umgebung",
    "Visual Studio Code · Extensions": "Visual Studio Code · Erweiterungen",
    "Cursor · Extensions": "Cursor · Erweiterungen",
    "Antigravity · Extensions": "Antigravity · Erweiterungen",
    "Antigravity IDE · Extensions": "Antigravity IDE · Erweiterungen",
  ]
}
