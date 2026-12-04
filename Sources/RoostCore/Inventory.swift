import Darwin
import Foundation

private struct FileKey: Hashable {
  let device: dev_t
  let inode: ino_t
}

/// Allocated bytes on one volume. A file with several names inside the root contributes once.
public struct DirectoryUsage: Equatable {
  public var bytes: Int64 = 0
  public var issue: String?
  public var containsCache = false
  public fileprivate(set) var complete = true
  fileprivate var shared: [FileKey: Int64] = [:]

  public static func measure(_ directory: URL) -> Self {
    var result = Self()
    guard (try? ensureDirectory(directory)) != nil, let path = strdup(directory.path) else {
      result.complete = false
      result.issue = "The folder is missing or is a symbolic link."
      return result
    }
    defer { free(path) }
    var paths: [UnsafeMutablePointer<CChar>?] = [path, nil]
    guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
      result.complete = false
      result.issue = "Cannot read the folder."
      return result
    }
    defer { fts_close(tree) }
    let uid = geteuid()
    var device: dev_t?
    var links = [ino_t: (found: Int, expected: Int, bytes: Int64)]()
    while true {
      errno = 0
      guard let node = fts_read(tree) else {
        if errno != 0 {
          result.complete = false
          result.issue = "Some items could not be read."
        }
        break
      }
      let e = node.pointee
      switch Int32(e.fts_info) {
      case FTS_DP: continue
      case FTS_DNR, FTS_ERR, FTS_NS, FTS_DC:
        result.complete = false
        result.issue = "Some items could not be read."
        continue
      default: break
      }
      guard let s = e.fts_statp?.pointee else {
        result.complete = false
        result.issue = "File information is unavailable."
        continue
      }
      if device == nil { device = s.st_dev }
      if s.st_dev != device {
        result.issue = "Contains a mounted volume."
        continue
      }
      if s.st_uid != uid { result.issue = "Contains files owned by another user." }
      let kind = s.st_mode & S_IFMT
      if kind == S_IFDIR {
        let name = String(cString: e.fts_path + Int(e.fts_pathlen) - Int(e.fts_namelen))
          .lowercased()
        if ["cache", "caches", ".cache", "code cache", "gpucache", "vector-cache"].contains(name)
          || name.hasSuffix("shadercache") || name.hasSuffix("graphitecache")
        {
          result.containsCache = true
        }
      } else if kind == S_IFREG && s.st_nlink > 1 {
        let found = links[s.st_ino]?.found ?? 0
        links[s.st_ino] = (found + 1, Int(s.st_nlink), Int64(s.st_blocks) * 512)
        if found > 0 { continue }
      } else if kind != S_IFREG && kind != S_IFLNK {
        result.issue = "Contains a special file."
      }
      result.bytes += Int64(s.st_blocks) * 512
    }
    for (inode, link) in links where link.found != link.expected {
      if let device { result.shared[FileKey(device: device, inode: inode)] = link.bytes }
    }
    if access(directory.deletingLastPathComponent().path, W_OK | X_OK) != 0 {
      result.issue = "Permission to move the source folder is missing."
    }
    return result
  }
}

public struct PackageUsage {
  public var parts: [String: DirectoryUsage] = [:]
  public var bytes: Int64 { allocatedTotal(parts.values) }
  public var issue: String? { parts.keys.sorted().compactMap { parts[$0]?.issue }.first }
  public var sharedFileBytes: Int64 {
    parts.values.reduce(into: [FileKey: Int64]()) { $0.merge($1.shared) { a, _ in a } }.values
      .reduce(0, +)
  }
  public var internalOnly = true

  /// Context for one package only. Shared references never contribute to the library total.
  public func includingReferences(_ references: [(URL, Int64?)]) -> Int64? {
    guard !references.isEmpty, parts.values.allSatisfy(\.complete) else { return nil }
    let managed = parts.keys.map { $0 + "/" }
    var counted = managed
    var total = bytes
    for (url, size) in references.sorted(by: { $0.0.path.count < $1.0.path.count }) {
      let path = url.standardizedFileURL.path + "/"
      if counted.contains(where: { path.hasPrefix($0) }) { continue }
      guard !managed.contains(where: { $0.hasPrefix(path) }), let size else { return nil }
      counted.append(path)
      total += size
    }
    return total
  }

  public static func measure(_ entry: Entry) -> Self {
    var result = Self()
    for path in entry.active ?? [] {
      if (try? Place.detect(path)) != .internalDisk { result.internalOnly = false }
      var measured = DirectoryUsage.measure(path)
      if measured.containsCache && entry.recipe.selectedSupport?.contains(path.path) == true {
        measured.issue = "The additional folder now contains a cache."
      }
      result.parts[path.path] = measured
    }
    return result
  }
}

/// Only links crossing component boundaries can contribute to two otherwise disjoint roots.
private func allocatedTotal(_ parts: some Sequence<DirectoryUsage>) -> Int64 {
  var seen = Set<FileKey>()
  var total: Int64 = 0
  for part in parts {
    total += part.bytes
    for (key, bytes) in part.shared where !seen.insert(key).inserted { total -= bytes }
  }
  return total
}

public struct InventoryTotals {
  public let measured: Int64
  public let eligible: Int64
  public let eligibleCount: Int
  public let blockedCount: Int
  public let incompleteCount: Int

  public init(_ packages: [PackageUsage]) {
    let internalPackages = packages.filter(\.internalOnly)
    let complete = internalPackages.filter { $0.parts.values.allSatisfy(\.complete) }
    let eligiblePackages = complete.filter { $0.issue == nil }
    measured = allocatedTotal(complete.flatMap { $0.parts.values })
    eligible = allocatedTotal(eligiblePackages.flatMap { $0.parts.values })
    eligibleCount = eligiblePackages.count
    blockedCount = complete.count - eligibleCount
    incompleteCount = packages.filter { !$0.parts.values.allSatisfy(\.complete) }.count
  }
}
