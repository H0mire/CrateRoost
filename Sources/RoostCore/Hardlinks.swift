import Darwin
import Foundation

struct SharedFile: Codable, Equatable {
  let inode: ino_t
  let members: [String]
}

/// One private directory beside each affected component, on the same filesystem.
/// Every pin is a directory entry for the live inode, never a copy of the file.
struct HardlinkSet: Codable {
  let id: UUID
  let sources: [URL]
  struct Component: Codable {
    let volume: String
    let files: [SharedFile]
  }
  var components: [Int: Component] = [:]

  func directory(_ index: Int) throws -> URL {
    guard sources.indices.contains(index), let component = components[index] else {
      throw RoostError("Ungültiger Hardlink-Beleg.")
    }
    let parent = sources[index].deletingLastPathComponent()
    try ensureDirectory(parent)
    guard
      try parent.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        == component.volume
    else {
      throw RoostError("Das ursprüngliche Volume der gemeinsam genutzten Dateien fehlt.")
    }
    return parent.appendingPathComponent(".crateroost-links-" + id.uuidString + "-" + String(index))
  }

  private func checkedDirectory(_ url: URL) throws {
    try ensureDirectory(url)
    var s = stat()
    guard lstat(url.path, &s) == 0, s.st_uid == geteuid(), s.st_mode & 0o077 == 0 else {
      throw RoostError("Hardlink-Verzeichnis hat unerwartete Zugriffsrechte: " + url.path)
    }
  }

  private func member(_ relative: String, in root: URL) throws -> URL {
    let names = relative.components(separatedBy: "/")
    guard names.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else {
      throw RoostError("Ungültiger relativer Hardlink-Pfad.")
    }
    let target = root.appendingPathComponent(relative)
    try ensureDirectory(target.deletingLastPathComponent())
    return target
  }

  private func check(_ url: URL, inode: ino_t, device: dev_t) throws {
    var s = stat()
    guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
      s.st_uid == geteuid(), s.st_dev == device, s.st_ino == inode
    else {
      throw RoostError(
        "Die ursprüngliche gemeinsam genutzte Datei fehlt oder wurde ersetzt: " + url.path)
    }
  }

  private func device(_ directory: URL) throws -> dev_t {
    var s = stat()
    guard lstat(directory.path, &s) == 0 else { throw RoostError(directory.path) }
    return s.st_dev
  }

  func pin() throws {
    for (index, component) in components {
      let dir = try directory(index)
      guard mkdir(dir.path, 0o700) == 0 else {
        throw RoostError("Hardlink-Verzeichnis konnte nicht angelegt werden: " + dir.path)
      }
      let dev = try device(dir)
      for file in component.files {
        try Task.checkCancellation()
        guard let first = file.members.first else { throw RoostError("Leere Hardlink-Gruppe.") }
        let source = try member(first, in: sources[index])
        let pin = dir.appendingPathComponent(String(file.inode))
        try check(source, inode: file.inode, device: dev)
        guard link(source.path, pin.path) == 0 else {
          throw RoostError("Hardlink konnte nicht gesichert werden: " + source.path)
        }
        try check(pin, inode: file.inode, device: dev)
      }
    }
  }

  func verifyPins() throws {
    for (index, component) in components {
      let dir = try directory(index)
      try checkedDirectory(dir)
      let dev = try device(dir)
      for file in component.files {
        try check(dir.appendingPathComponent(String(file.inode)), inode: file.inode, device: dev)
      }
    }
  }

  /// Only replace extracted files in private staging, after tar has closed.
  func reconnect(_ index: Int, in stage: URL) throws {
    guard let component = components[index] else { return }
    let dir = try directory(index)
    try checkedDirectory(dir)
    let dev = try device(dir)
    for file in component.files {
      let pin = dir.appendingPathComponent(String(file.inode))
      try check(pin, inode: file.inode, device: dev)
      for relative in file.members {
        let target = try member(relative, in: stage)
        var s = stat()
        guard lstat(target.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_dev == dev else {
          throw RoostError(
            "Hardlink-Ziel im entpackten Paket fehlt oder liegt auf einem anderen Volume.")
        }
        let parent = target.deletingLastPathComponent()
        var parentInfo = stat()
        guard lstat(parent.path, &parentInfo) == 0 else { throw RoostError(parent.path) }
        let mode = parentInfo.st_mode & 0o7777
        if mode & 0o300 != 0o300, chmod(parent.path, mode | 0o300) != 0 {
          throw RoostError(parent.path)
        }
        // An error discards this stage. Never write into a published file or the live inode.
        guard unlink(target.path) == 0, link(pin.path, target.path) == 0 else {
          throw RoostError("Hardlink konnte nicht wiederhergestellt werden: " + relative)
        }
        if mode & 0o300 != 0o300, chmod(parent.path, mode) != 0 { throw RoostError(parent.path) }
        let times = [parentInfo.st_atimespec, parentInfo.st_mtimespec]
        guard utimensat(AT_FDCWD, parent.path, times, 0) == 0 else { throw RoostError(parent.path) }
        try check(target, inode: file.inode, device: dev)
      }
    }
  }

  func verifyMembers(in roots: [URL]) throws {
    for (index, component) in components {
      guard roots.indices.contains(index) else { throw RoostError("Unvollständige Installation.") }
      let dev = try device(directory(index).deletingLastPathComponent())
      for file in component.files {
        for relative in file.members {
          try check(member(relative, in: roots[index]), inode: file.inode, device: dev)
        }
      }
    }
  }

  /// Idempotent after a crash. Never remove an unexpected object at a recorded path.
  func release() throws {
    for (index, component) in components {
      let dir = try directory(index)
      if !exists(dir) { continue }
      try checkedDirectory(dir)
      let dev = try device(dir)
      for file in component.files {
        let pin = dir.appendingPathComponent(String(file.inode))
        if !exists(pin) { continue }
        try check(pin, inode: file.inode, device: dev)
        guard unlink(pin.path) == 0 else {
          throw RoostError("Hardlink konnte nicht freigegeben werden: " + pin.path)
        }
      }
      guard rmdir(dir.path) == 0 else {
        throw RoostError("Hardlink-Verzeichnis konnte nicht entfernt werden: " + dir.path)
      }
    }
  }
}
