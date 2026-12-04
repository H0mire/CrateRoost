import Foundation

/// A local macOS bookmark identifies the chosen folder across app launches.
public enum NASArchiveFolder {
  public static func bookmark(for directory: URL) throws -> Data {
    try validate(directory)
    return try directory.bookmarkData(
      options: [], includingResourceValuesForKeys: [.pathKey], relativeTo: nil)
  }

  /// Read the last chosen path for display without connecting to the server.
  public static func displayPath(_ bookmark: Data) -> String? {
    URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path
  }

  public static func isAllowed(_ bookmark: Data, folders: [String]?) -> Bool {
    guard let folders else { return true }
    guard let path = displayPath(bookmark) else { return false }
    return folders.contains(path)
  }

  public static func resolve(_ bookmark: Data) throws -> URL {
    var stale = false
    guard
      let directory = try? URL(
        resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
        relativeTo: nil, bookmarkDataIsStale: &stale)
    else {
      throw RoostError(
        "NAS-Ordner nicht erreichbar. Verbinde die Freigabe oder wähle in den Einstellungen einen anderen Ordner."
      )
    }
    try validate(directory)
    return directory
  }

  private static func validate(_ directory: URL) throws {
    try ensureDirectory(directory)
    guard try Place.detect(directory) == .nas else {
      throw RoostError("Wähle einen Ordner auf einer eingebundenen Netzwerkfreigabe.")
    }
    let values = try directory.resourceValues(forKeys: [.isWritableKey, .volumeIsReadOnlyKey])
    guard values.isWritable == true, values.volumeIsReadOnly != true else {
      throw RoostError("Der NAS-Ordner ist nicht beschreibbar.")
    }
  }
}
