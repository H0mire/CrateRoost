import Foundation

extension Recipe {
  struct Application {
    let name: String
    let filename: String
    let bundleID: String
    let scope: String
    var portable = false
  }

  static let appCatalog: [Application] = {
    var catalog = [
      Application(
        name: "Android Studio", filename: "Android Studio.app",
        bundleID: "com.google.android.studio",
        scope:
          "Includes the IDE, its bundled Java runtime, and bundled plugins. Separately installed Android SDKs, emulators, and projects stay on this Mac."
      ),
      Application(
        name: "3D Slicer", filename: "Slicer.app", bundleID: "org.slicer.slicer",
        scope:
          "Includes Slicer and the modules and extensions installed in its app bundle. Images and scenes stored elsewhere stay on this Mac."
      ),
      Application(
        name: "GIMP", filename: "GIMP.app", bundleID: "org.gimp.gimp",
        scope:
          "Includes the image editor and its bundled libraries and tools. Personal brushes, user plugins, and images outside the app stay on this Mac."
      ),
      Application(
        name: "OBS Studio", filename: "OBS.app", bundleID: "com.obsproject.obs-studio",
        scope:
          "Includes OBS and its bundled plugins and frameworks. Profiles, scene collections, and recordings stored separately stay on this Mac."
      ),
      Application(
        name: "VLC", filename: "VLC.app", bundleID: "org.videolan.vlc",
        scope:
          "Includes the player, codecs, and bundled plugins. Media and personal settings stay on this Mac.",
        portable: true),
      Application(
        name: "IINA", filename: "IINA.app", bundleID: "com.colliderli.iina",
        scope:
          "Includes the player and its bundled playback libraries. Media, user plugins, and personal settings stay on this Mac."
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
        scope: "Includes the app bundle and its embedded components.")
    }
    return catalog
  }()

  /// Only claim known installations whose on-disk bundle identity and executable match.
  static func applications(in directory: URL) -> [Recipe] {
    appCatalog.compactMap { app in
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
