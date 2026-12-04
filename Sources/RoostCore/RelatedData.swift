import AppKit
import CryptoKit
import Darwin
import Foundation

public struct RelatedDirectory: Identifiable {
  public var id: String { url.path }
  public let url: URL
  public let reason: String
  public let bytes: Int64?
  public let measuredAt: Date?
  public let selectable: Bool
}

/// A dated observation for a referenced directory, bound to its path, volume and inode.
public struct ReferenceSize: Codable {
  public let bytes: Int64
  public let date: Date

  private static func record(_ url: URL) throws -> URL {
    var s = stat()
    try ensureDirectory(url)
    guard lstat(url.path, &s) == 0 else {
      throw RoostError("Could not identify the volume.")
    }
    let volume =
      try url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
      ?? "mounted-device-" + String(s.st_dev)
    let identity = [
      url.path, volume, String(s.st_ino), String(s.st_birthtimespec.tv_sec),
      String(s.st_birthtimespec.tv_nsec),
    ].joined(separator: "|")
    let store = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CrateRoost/ReferenceSizes")
    return store.appendingPathComponent(hex(SHA256.hash(data: Data(identity.utf8))) + ".json")
  }
  static func last(_ url: URL) -> Self? {
    guard let file = try? record(url), let data = try? Data(contentsOf: file) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }
  public static func measure(_ url: URL) throws -> Self {
    let file = try record(url)
    let usage = DirectoryUsage.measure(url)
    guard usage.complete, try file == record(url) else {
      throw RoostError("Could not read the entire folder, or the volume changed.")
    }
    let result = Self(bytes: usage.bytes, date: Date())
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(result).write(to: file, options: .atomic)
    return result
  }
}

extension Recipe {
  /// Only propose bounded directories. A suggestion becomes a component by explicit selection.
  public func relatedData(reserved: [URL]) -> [RelatedDirectory] {
    guard let app = originals.first, app.pathExtension == "app",
      let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let bundleID = info["CFBundleIdentifier"] as? String, closeApps.contains(bundleID),
      bundleID.lowercased() == id
    else { return [] }
    let home = fm.homeDirectoryForCurrentUser
    let support = home.appendingPathComponent("Library/Application Support")
    var candidates = [(URL, String, Bool)]()
    func add(_ relative: String, _ reason: String) {
      candidates.append((support.appendingPathComponent(relative), reason, true))
    }
    switch bundleID {
    case "com.obsproject.obs-studio":
      add("obs-studio/basic/profiles", "OBS profile folder identified by the package recipe")
      add("obs-studio/basic/scenes", "OBS scene collections identified by the package recipe")
    case "com.google.android.studio":
      let google = support.appendingPathComponent("Google")
      for name in (try? fm.contentsOfDirectory(atPath: google.path)) ?? []
      where name.range(of: #"^AndroidStudio[0-9]+(\.[0-9]+)*$"#, options: .regularExpression) != nil
      {
        add("Google/" + name, "Configuration folder for this version of Android Studio")
      }
      let sdk = home.appendingPathComponent("Library/Android/sdk").resolvingSymlinksInPath()
      if fm.fileExists(atPath: sdk.appendingPathComponent("platform-tools/adb").path) {
        candidates.append((sdk, "Shared Android SDK", false))
      }
    case "com.DAZ.DAZStudio":
      add("DAZ 3D/Studio6/ShaderMixer", "DAZ Studio · Shader Mixer")
      add("DAZ 3D/Studio6/shaders", "DAZ Studio · Shaders")
      for domain in ["com.daz.Studio6", "com.daz.Studio"] {
        let config = home.appendingPathComponent("Library/Preferences/" + domain + ".plist")
        if let bytes = try? Data(contentsOf: config),
          let plist = try? PropertyListSerialization.propertyList(from: bytes, format: nil)
            as? [String: Any]
        {
          func visit(_ dict: [String: Any]) {
            for (key, value) in dict {
              if let nested = value as? [String: Any] { visit(nested) }
              if let path = value as? String, path.hasPrefix("/"),
                key.range(of: #"(?:^|[\\/])ContentDir[0-9]+$"#, options: .regularExpression) != nil
              {
                candidates.append(
                  (
                    URL(fileURLWithPath: path), "Content library configured in DAZ Studio",
                    false
                  ))
              }
            }
          }
          visit(plist)
        }
      }
    default:
      add(bundleID, "Folder name matches the bundle ID")
      let name = app.deletingPathExtension().lastPathComponent
      if name.count >= 4 { add(name, "Same app name · Verify the association") }
    }
    let otherCopy = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID).contains
    {
      $0.resolvingSymlinksInPath().path != app.path && fm.fileExists(atPath: $0.path)
    }
    var seen = Set<String>()
    return candidates.compactMap { url, why, optional in
      guard seen.insert(url.path.lowercased()).inserted, (try? ensureDirectory(url)) != nil,
        let place = try? Place.detect(url)
      else { return nil }
      if optional {
        guard place == .internalDisk, !otherCopy,
          !reserved.contains(where: {
            let path = $0.path.lowercased() + "/"
            let candidate = url.path.lowercased() + "/"
            return path.hasPrefix(candidate) || candidate.hasPrefix(path)
          })
        else { return nil }
      }
      if !optional {
        let last = ReferenceSize.last(url)
        return RelatedDirectory(
          url: url, reason: why + " · " + place.title, bytes: last?.bytes,
          measuredAt: last?.date, selectable: false)
      }
      let usage = DirectoryUsage.measure(url)
      if usage.containsCache || usage.issue != nil { return nil }
      return RelatedDirectory(
        url: url, reason: why, bytes: usage.bytes, measuredAt: nil, selectable: true)
    }
  }
}

extension Library {
  public func setSupport(_ path: URL, included: Bool, for id: String) throws {
    var entry = try load(id)
    guard !entry.needsRecovery, entry.archive == nil,
      entry.active?.map(\.path) == entry.recipe.originals.map(\.path)
    else {
      throw RoostError("Additional folders can only be selected at the original install location.")
    }
    var selected = entry.recipe.selectedSupport ?? []
    if included {
      let others = try entries().filter { $0.id != id }.flatMap { $0.recipe.originals }
      guard !entry.recipe.originals.contains(where: { $0.path == path.path }),
        entry.recipe.relatedData(reserved: others).contains(where: {
          $0.url.path == path.path && $0.selectable
        })
      else {
        throw RoostError("This additional folder is unavailable or already assigned.")
      }
      selected.append(path.path)
      entry.recipe.components.append(path.path)
    } else {
      guard selected.contains(path.path) else { throw RoostError("Not an optional component.") }
      selected.removeAll { $0 == path.path }
      entry.recipe.components.removeAll { $0 == path.path }
    }
    entry.recipe.selectedSupport = selected.isEmpty ? nil : selected
    try entry.recipe.validate()
    entry.active = entry.recipe.originals
    try save(entry)
  }
}
