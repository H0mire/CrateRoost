import Foundation

public struct RoostError: LocalizedError {
  public let errorDescription: String?
  public init(_ message: String) { errorDescription = message }
}

public enum Place: String, Codable, Hashable, CaseIterable {
  case internalDisk, externalDisk, nas
  public var title: String {
    switch self {
    case .internalDisk: return "Interne Festplatte"
    case .externalDisk: return "Externe Festplatte"
    case .nas: return "NAS"
    }
  }

  public static func detect(_ directory: URL) throws -> Self {
    let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsReadOnlyKey]
    let info = try directory.resourceValues(forKeys: keys)
    guard info.volumeIsLocal != nil else { throw RoostError("Volume ist nicht verfügbar.") }
    if info.volumeIsLocal == false { return .nas }
    if info.volumeIsInternal == true { return .internalDisk }
    guard info.volumeIsInternal == false else { throw RoostError("Datenträgertyp unbekannt.") }
    return .externalDisk
  }
}

public struct Recipe: Codable, Identifiable, Equatable {
  public let id: String
  public let title: String
  public internal(set) var components: [String]
  public let archives: [Place]
  public let externalInstall: Bool
  public let closeApps: [String]
  /// Optional per-volume archive directory allowlist. Missing keys permit a folder chooser.
  public var archiveFolders: [String: [String]]?
  /// When present, restrict portable installations to these exact external base directories.
  public var externalFolders: [String]?
  public var modules: [String]?
  public var scopeNote: String?
  public internal(set) var selectedSupport: [String]?
  public var allowsExternalInstall: Bool { externalInstall && (selectedSupport ?? []).isEmpty }
  public init(
    id: String, title: String, components: [String], archives: [Place], externalInstall: Bool,
    closeApps: [String]
  ) {
    self.id = id
    self.title = title
    self.components = components
    self.archives = archives
    self.externalInstall = externalInstall
    self.closeApps = closeApps
  }
  public var originals: [URL] {
    components.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
  }

  public func validate() throws {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let allowed = [
      "/Applications/", home + "/Applications/", home + "/CrateRoost Packages/",
      home + "/Library/Application Support/", home + "/Documents/", home + "/Projects/",
      home + "/Datasets/",
    ]
    guard id.range(of: #"^[a-z0-9][a-z0-9.-]{0,95}$"#, options: .regularExpression) != nil,
      !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      (1...64).contains(components.count), !archives.isEmpty, Set(archives).count == archives.count
    else {
      throw RoostError("Ungültiges Paketrezept.")
    }
    let paths = originals.map(\.path)
    if let selectedSupport {
      guard Set(selectedSupport).count == selectedSupport.count,
        selectedSupport.allSatisfy({ paths.dropFirst().contains($0) })
      else {
        throw RoostError("Ungültige optionale Paketbestandteile.")
      }
    }
    for (index, path) in paths.enumerated() {
      guard
        allowed.contains(where: { path.hasPrefix($0) && path.count > $0.count })
          || DataCatalog.permits(originals[index], home: URL(fileURLWithPath: home)),
        !path.lowercased().contains("/application support/crateroost"),
        !path.lowercased().contains("/crateroost.app"),
        path == originals[index].standardizedFileURL.path,
        !paths.enumerated().contains(where: {
          $0.offset != index
            && (path.lowercased() == $0.element.lowercased()
              || path.lowercased().hasPrefix($0.element.lowercased() + "/"))
        })
      else {
        throw RoostError("Unzulässiger oder überlappender Paketpfad: \(path)")
      }
    }
    for (key, locations) in archiveFolders ?? [:] {
      guard archives.contains(where: { $0.rawValue == key }), !locations.isEmpty else {
        throw RoostError("Ungültige Archivpfade.")
      }
    }
    let folders = (archiveFolders ?? [:]).values.flatMap { $0 } + (externalFolders ?? [])
    guard
      folders.allSatisfy({
        $0.hasPrefix("/") && URL(fileURLWithPath: $0).standardizedFileURL.path == $0
      }),
      externalFolders == nil || (externalInstall && externalFolders?.isEmpty == false)
    else {
      throw RoostError("Zielvorgaben benötigen absolute, eindeutige Ordnerpfade.")
    }
    // A Unity installation has a version-bound Hub path and module layout.
    if paths.contains(where: { $0.hasPrefix("/Applications/Unity/Hub/Editor/") }) && externalInstall
    {
      throw RoostError("Unity-Hub-Versionen benötigen ihren ursprünglichen Installationspfad.")
    }
  }

  public static func unity() -> [Recipe] {
    let base = URL(fileURLWithPath: "/Applications/Unity/Hub/Editor")
    let children =
      (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil))
      ?? []
    return children.sorted { $0.path < $1.path }.compactMap { folder in
      let version = folder.lastPathComponent
      guard version.range(of: #"^[0-9][0-9A-Za-z.]+$"#, options: .regularExpression) != nil,
        FileManager.default.fileExists(
          atPath: folder.appendingPathComponent("Unity.app/Contents/MacOS/Unity").path)
      else { return nil }
      var recipe = Recipe(
        id: "unity-" + version.lowercased(), title: "Unity " + version, components: [folder.path],
        archives: [.externalDisk, .nas, .internalDisk], externalInstall: false,
        closeApps: ["com.unity3d.UnityEditor5.x", "com.unity3d.unityhub"])
      struct Module: Decodable {
        let name: String
        let selected: Bool?
        let destination: String?
      }
      if let data = try? Data(contentsOf: folder.appendingPathComponent("modules.json")),
        let modules = try? JSONDecoder().decode([Module].self, from: data)
      {
        recipe.modules = modules.filter {
          $0.selected == true && $0.destination?.hasPrefix("{UNITY_PATH}/") == true
        }.map(\.name)
      }
      return recipe
    }
  }
}

public struct Archive: Codable, Equatable {
  public let folder: URL
  public let place: Place
  let parts: [[Part]]
  let trees: [String]
  public let bytes: Int64
}
public struct Entry: Identifiable, Codable {
  public var id: String { recipe.id }
  public internal(set) var recipe: Recipe
  public var active: [URL]?
  public var archive: Archive?
  public internal(set) var lastUsedBeforeArchive: Date?
  var hardlinks: HardlinkSet?
  var packingHardlinks: HardlinkSet?
  public var linkedInstallPaths: [URL]? { hardlinks?.sources }
  public var allowsExternalInstall: Bool { hardlinks == nil && recipe.allowsExternalInstall }
  var retirement: UUID?
  var deleting: Int?
  var approved: Bool?
  var installVolume: String?
  var restoring: [URL]?
  var restoreID: UUID?
  var ready: [String: String]?
  var packing: URL?
  var packingPlace: Place?
  var obsolete: Archive?
  public var canCancelRetirement: Bool {
    retirement != nil && deleting == nil && active?.allSatisfy(exists) == true
  }
  public var needsRecovery: Bool {
    retirement != nil || restoring != nil || packing != nil || obsolete != nil
  }
  public init(recipe: Recipe) {
    self.recipe = recipe
    active = recipe.originals
  }
}
