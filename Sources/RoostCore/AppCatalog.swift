import Foundation

extension Recipe {
  /// Only claim known installations whose on-disk bundle identity and executable match.
  static func applications(in directory: URL) -> [Recipe] {
    struct Application {
      let name: String
      let filename: String
      let bundleID: String
      let scope: String
      var portable = false
    }

    var catalog = [
      Application(
        name: "Android Studio", filename: "Android Studio.app",
        bundleID: "com.google.android.studio",
        scope:
          "IDE mit eingebetteter Java-Laufzeit und mitgelieferten Plugins. Separat installierte Android-SDKs, Emulatoren und Projekte bleiben lokal."
      ),
      Application(
        name: "3D Slicer", filename: "Slicer.app", bundleID: "org.slicer.slicer",
        scope:
          "Slicer mit allen im App-Bundle installierten Modulen und Erweiterungen. Extern gespeicherte Bilddaten und Szenen bleiben lokal."
      ),
      Application(
        name: "GIMP", filename: "GIMP.app", bundleID: "org.gimp.gimp",
        scope:
          "Bildeditor mit mitgelieferten Bibliotheken und Werkzeugen. Persönliche Pinsel, Benutzer-Plug-ins und Bilddateien außerhalb der App bleiben lokal."
      ),
      Application(
        name: "OBS Studio", filename: "OBS.app", bundleID: "com.obsproject.obs-studio",
        scope:
          "OBS mit eingebetteten Plug-ins und Frameworks. Separat gespeicherte Profile, Szenensammlungen und Aufnahmen bleiben lokal."
      ),
      Application(
        name: "VLC", filename: "VLC.app", bundleID: "org.videolan.vlc",
        scope:
          "Player mit Codecs und mitgelieferten Plug-ins. Medien und persönliche Einstellungen bleiben lokal.",
        portable: true),
      Application(
        name: "IINA", filename: "IINA.app", bundleID: "com.colliderli.iina",
        scope:
          "Player mit eingebetteten Wiedergabebibliotheken. Medien, Benutzer-Plug-ins und persönliche Einstellungen bleiben lokal."
      ),
    ]
    let additional = [
      ("MATLAB R2024b", "MATLAB_R2024b", "com.mathworks.matlab"),
      ("DAZ Studio", "DAZ 3D/DAZStudio6 64-bit/DAZStudio", "com.DAZ.DAZStudio"),
      ("Docker Desktop", "Docker", "com.docker.docker"),
      ("Visual Studio Code", "Visual Studio Code", "com.microsoft.VSCode"),
      ("AnythingLLM", "AnythingLLM", "com.anythingllm"),
      ("Claude", "Claude", "com.anthropic.claudefordesktop"),
      ("Google Chrome", "Google Chrome", "com.google.Chrome"),
      ("calibre", "calibre", "net.kovidgoyal.calibre"),
      ("VRoid Studio", "VRoidStudio", "net.pixiv.vroid.macosx"),
      ("RStudio", "RStudio", "com.rstudio.desktop"),
      ("UTM", "UTM", "com.utmapp.UTM"), ("LM Studio", "LM Studio", "ai.elementlabs.lmstudio"),
      ("Cursor", "Cursor", "com.todesktop.230313mzl4w4u92"),
      ("Antigravity IDE", "Antigravity IDE", "com.google.antigravity-ide"),
      ("Antigravity", "Antigravity", "com.google.antigravity"),
      ("CurseForge", "CurseForge", "com.overwolf.curseforge"),
      ("Firefox", "Firefox", "org.mozilla.firefox"),
      ("Unity Hub", "Unity Hub", "com.unity3d.unityhub"),
      ("GitHub Desktop", "GitHub Desktop", "com.github.GitHubClient"),
      ("OpenCode", "OpenCode", "ai.opencode.desktop"),
      ("Telegram", "Telegram", "ru.keepcoder.Telegram"),
      ("Chromium", "Chromium", "io.ungoogled-software.ungoogled-chromium"),
      ("balenaEtcher", "balenaEtcher", "io.balena.etcher"),
      ("KDE Connect", "KDE Connect", "org.kde.kdeconnect"),
      ("draw.io", "draw.io", "com.jgraph.drawio.desktop"),
      ("Roblox", "Roblox", "com.roblox.RobloxPlayer"),
      ("Stability Matrix", "Stability Matrix", "ai.lykos.stabilitymatrix"),
      ("SideQuest", "SideQuest", "com.sidequestvr.app"),
      ("DBeaver", "DBeaver", "org.jkiss.dbeaver.core.product"),
      ("GameHub", "GameHub", "com.gamemac.www"),
      ("ChatGPT", "ChatGPT", "com.openai.codex"),
      ("ChatGPT Atlas", "ChatGPT Atlas", "com.openai.atlas"),
    ]
    catalog += additional.map {
      Application(
        name: $0.0, filename: $0.1 + ".app", bundleID: $0.2,
        scope: "Programmpaket mit seinen eingebetteten Komponenten.")
    }
    return catalog.compactMap { app in
      let root = directory.appendingPathComponent(app.filename)
      guard (try? ensureDirectory(root)) != nil else { return nil }
      let contents = root.appendingPathComponent("Contents")
      guard let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
        let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
          as? [String: Any],
        info["CFBundleIdentifier"] as? String == app.bundleID,
        info["CFBundlePackageType"] as? String == "APPL",
        let binary = info["CFBundleExecutable"] as? String, !binary.isEmpty,
        !binary.contains("/"), binary != ".", binary != ".."
      else { return nil }
      let executable = contents.appendingPathComponent("MacOS").appendingPathComponent(binary)
      let resolved = executable.resolvingSymlinksInPath()
      guard resolved.path.hasPrefix(root.path + "/"),
        (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
        fm.isExecutableFile(atPath: resolved.path)
      else { return nil }
      var recipe = Recipe(
        id: app.bundleID.lowercased(), title: app.name, components: [root.path],
        archives: [.externalDisk, .nas, .internalDisk], externalInstall: app.portable,
        closeApps: [app.bundleID])
      recipe.scopeNote = app.scope
      return recipe
    }
  }

  public static func installed() -> [Recipe] {
    unity() + applications(in: URL(fileURLWithPath: "/Applications")) + DataCatalog.installed()
  }
}
