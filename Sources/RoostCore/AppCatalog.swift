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

    let catalog = [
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
        id: app.bundleID, title: app.name, components: [root.path],
        archives: [.externalDisk, .nas, .internalDisk], externalInstall: app.portable,
        closeApps: [app.bundleID])
      recipe.scopeNote = app.scope
      return recipe
    }
  }

  public static func installed() -> [Recipe] {
    unity() + applications(in: URL(fileURLWithPath: "/Applications"))
  }
}
