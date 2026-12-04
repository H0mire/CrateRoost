import AppKit
import Darwin
import Foundation

public final class Library {
  let root: URL
  // Process-local only. A resumed operation on a new launch verifies the bytes again.
  private var checked: [URL: String] = [:]
  private func signature(_ url: URL, _ part: Part) throws -> String {
    var s = stat()
    guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else {
      throw RoostError("An archive part is missing.")
    }
    return [
      part.sha256, String(s.st_dev), String(s.st_ino), String(s.st_size),
      String(s.st_mtimespec.tv_sec), String(s.st_mtimespec.tv_nsec),
      String(s.st_ctimespec.tv_sec), String(s.st_ctimespec.tv_nsec),
    ].joined(separator: "|")
  }
  private func checkedPart(_ url: URL, _ part: Part, didRead: (Int64) -> Void = { _ in }) throws
    -> Data
  {
    let before = try signature(url, part)
    let bytes = try readPart(url, part, didRead: didRead)
    if try signature(url, part) == before {
      checked[url] = before
    } else {
      // SMB servers may settle timestamps on close. Verify bytes again
      // and leave this part out of the metadata fast path.
      checked.removeValue(forKey: url)
      _ = try readPart(url, part)
    }
    return bytes
  }
  private var lockFD: Int32 = -1
  public init(root: URL? = nil) throws {
    self.root =
      root
      ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
        "CrateRoost")
    try fm.createDirectory(
      at: self.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    lockFD = open(
      self.root.appendingPathComponent("library.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
      throw RoostError("The library is already open or cannot be written to.")
    }
  }
  deinit { if lockFD >= 0 { close(lockFD) } }
  public func entries() throws -> [Entry] {
    try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter {
      $0.pathExtension == "json"
    }
    .map { url in
      var entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: url))
      entry.recipe.translateLegacyCatalogText()
      return entry
    }.sorted {
      $0.recipe.title < $1.recipe.title
    }
  }
  func save(_ entry: Entry) throws {
    let data = try JSONEncoder().encode(entry)
    let file = root.appendingPathComponent(entry.id + ".json")
    try data.write(to: file, options: .atomic)
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.synchronize()
  }
  public func register(_ recipe: Recipe) throws {
    try recipe.validate()
    for path in recipe.originals {
      try ensureDirectory(path)
      guard try Place.detect(path) == .internalDisk else {
        throw RoostError("The source must be on the internal drive.")
      }
    }
    let current = try entries()
    guard !current.contains(where: { $0.id == recipe.id }) else {
      throw RoostError("The package is already in the library.")
    }
    for other in current.flatMap({ $0.recipe.originals }) {
      for path in recipe.originals where overlaps(path, other) {
        throw RoostError("This component already belongs to a package.")
      }
    }
    try save(Entry(recipe: recipe))
  }
  /// Keep an existing registration, including archived packages and imported recipes.
  public func registerDiscovered(_ recipes: [Recipe]) throws -> [String] {
    var current = try entries()
    var failures: [String] = []
    for recipe in recipes {
      if current.contains(where: { entry in
        entry.id == recipe.id
          || entry.recipe.originals.contains { path in
            recipe.originals.contains { overlaps(path, $0) }
          }
      }) {
        continue
      }
      do {
        try register(recipe)
        current.append(Entry(recipe: recipe))
      } catch {
        failures.append(recipe.title + " · " + error.localizedDescription)
      }
    }
    return failures
  }

  private func overlaps(_ a: URL, _ b: URL) -> Bool {
    let a = a.standardizedFileURL.path.lowercased() + "/"
    let b = b.standardizedFileURL.path.lowercased() + "/"
    return a.hasPrefix(b) || b.hasPrefix(a)
  }
  func load(_ id: String) throws -> Entry {
    guard let entry = try entries().first(where: { $0.id == id }) else {
      throw RoostError("Unknown package.")
    }
    try entry.recipe.validate()
    return entry
  }
  private func closedApps(_ entry: Entry) throws {
    for id in entry.recipe.closeApps
    where !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
      throw RoostError("Quit \(id) first.")
    }
  }
  private func noOpenFiles(_ directory: URL) throws {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    process.arguments = ["-nP", "-t", "+D", directory.path]
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let result = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 1, result.isEmpty else {
      throw RoostError("Close open files and check read access in \(directory.path).")
    }
  }

  public func archive(_ id: String, directory: URL, place: Place, progress: (String, Int64) -> Void)
    throws
  {
    try archive(id, directory: directory, place: place, reporting: { $0.notify(progress) })
  }

  public func archive(
    _ id: String, directory: URL, place: Place, reporting report: (TransferEvent) -> Void
  ) throws {
    var entry = try load(id)
    guard !entry.needsRecovery, entry.recipe.archives.contains(place) else {
      throw RoostError("This archive destination is not allowed.")
    }
    try ensureDirectory(directory)
    guard try Place.detect(directory) == place else {
      throw RoostError("The selected folder is on a different type of drive.")
    }
    if let allowed = entry.recipe.archiveFolders?[place.rawValue],
      !allowed.contains(directory.standardizedFileURL.path)
    {
      throw RoostError("This folder is not an allowed destination for this package.")
    }
    let sources = entry.active ?? []
    for source in sources {
      guard
        !(directory.standardizedFileURL.path.lowercased() + "/").hasPrefix(
          source.standardizedFileURL.path.lowercased() + "/")
      else { throw RoostError("The destination is inside the package.") }
      try ensureDirectory(source)
    }
    if let old = entry.archive,
      directory.standardizedFileURL.path.hasPrefix(old.folder.standardizedFileURL.path + "/")
        || directory.path == old.folder.path
    {
      throw RoostError("Choose a folder outside the current archive.")
    }
    if !sources.isEmpty {
      try closedApps(entry)
      if let selected = entry.recipe.selectedSupport, !selected.isEmpty {
        let reserved = try entries().filter { $0.id != id }.flatMap { $0.recipe.originals }
        let available = Set(
          entry.recipe.relatedData(reserved: reserved).filter(\.selectable).map { $0.url.path })
        guard Set(selected).isSubset(of: available) else {
          throw RoostError(
            "An additional folder’s association has changed. Review the selection.")
        }
      }
    }
    if let date = Entry.mostRecentUse(at: entry.usageLocations) {
      entry.lastUsedBeforeArchive = max(entry.lastUsedBeforeArchive ?? date, date)
    }
    let destination = directory.appendingPathComponent(
      entry.id + "-" + UUID().uuidString + ".roost")
    let prior = entry
    entry.packing = destination
    entry.packingPlace = place
    try save(entry)
    do {
      try fm.createDirectory(at: destination, withIntermediateDirectories: false)
    } catch {
      entry.packing = nil
      entry.packingPlace = nil
      try save(entry)
      throw error
    }
    var committed = false
    var pendingPins: HardlinkSet?
    defer {
      if !committed {
        do {
          try pendingPins?.release()
          try fm.removeItem(at: destination)
          try save(prior)
        } catch { /* The persisted intent allows a retry after reconnecting. */  }
      }
    }
    var parts = [[Part]]()
    var trees = [String]()
    let old = entry.archive
    if entry.active != nil {
      report(.status("Checking package contents"))
      var estimatedBytes: Int64 = 0
      var pins = HardlinkSet(id: UUID(), sources: sources)
      for (i, source) in sources.enumerated() {
        var files: [SharedFile] = []
        trees.append(
          try generation(
            source, sharedFiles: { files = $0 }, estimateArchiveBytes: { estimatedBytes += $0 }))
        if !files.isEmpty {
          guard
            let volume = try source.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
          else {
            throw RoostError("Hard links require a source volume with a stable volume ID.")
          }
          pins.components[i] = HardlinkSet.Component(volume: volume, files: files)
        }
        if entry.recipe.selectedSupport?.contains(source.path) == true
          && DirectoryUsage.measure(source).containsCache
        {
          throw RoostError("The additional folder contains a cache. Deselect it before offloading.")
        }
      }
      if !pins.components.isEmpty {
        // Journal before adding any directory entries. Pinning changes inode ctime;
        // capture the transfer baseline after every component has its pins.
        entry.packingHardlinks = pins
        try save(entry)
        pendingPins = pins
        try pins.pin()
        for (i, component) in pins.components {
          var files: [SharedFile] = []
          trees[i] = try generation(sources[i], sharedFiles: { files = $0 })
          guard files == component.files else {
            throw RoostError("Hard links changed during verification.")
          }
        }
        try pins.verifyMembers(in: sources)
      }
      report(.begin("Archiving", bytes: estimatedBytes, pass: 1, passes: 2))
      for (i, source) in sources.enumerated() {
        parts.append(try pack(source, into: destination, index: i, progress: report))
        guard try generation(source) == trees[i] else {
          throw RoostError("The package changed while it was being read.")
        }
      }
    } else if let old {
      report(.begin("Transferring", bytes: old.bytes, pass: 1, passes: 2))
      for (i, group) in old.parts.enumerated() {
        for (j, part) in group.enumerated() {
          let bytes = try checkedPart(partURL(old.folder, i, j), part)
          let url = partURL(destination, i, j)
          let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
          guard fd >= 0 else { throw RoostError("Could not create the archive part.") }
          let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
          try writePart(bytes, to: output) { report(.advance("Transferring", $0)) }
          try output.close()
        }
      }
      parts = old.parts
      trees = old.trees
    } else {
      throw RoostError("No package source is available.")
    }
    let receipt = Archive(
      folder: destination, place: place, parts: parts, trees: trees,
      bytes: parts.flatMap { $0 }.reduce(0) { $0 + Int64($1.size) })
    try verify(receipt, pass: 2, report)
    entry.packingHardlinks = nil
    if entry.active != nil { entry.hardlinks = pendingPins }
    entry.archive = receipt
    entry.packing = nil
    entry.packingPlace = nil
    entry.obsolete = old
    if entry.active != nil { entry.retirement = UUID() }
    try JSONEncoder().encode(entry).write(
      to: destination.appendingPathComponent("receipt.json"), options: .atomic)
    try save(entry)
    committed = true
    if entry.retirement != nil { try retire(&entry, report) }
    report(.status("Finishing"))
    try cleanup(&entry)
  }
  private func cleanup(_ entry: inout Entry) throws {
    guard let old = entry.obsolete else { return }
    let parent = old.folder.deletingLastPathComponent()
    try ensureDirectory(parent)
    guard try Place.detect(parent) == old.place else {
      throw RoostError("The previous archive volume is unavailable.")
    }
    if exists(old.folder) {
      try ensureDirectory(old.folder)
      for (i, group) in old.parts.enumerated() {
        for (j, part) in group.enumerated() {
          let url = partURL(old.folder, i, j)
          guard exists(url) else { continue }
          if try checked[url] != signature(url, part) { _ = try checkedPart(url, part) }
          checked.removeValue(forKey: url)
          try fm.removeItem(at: url)
        }
      }
      let receipt = old.folder.appendingPathComponent("receipt.json")
      if exists(receipt) { try fm.removeItem(at: receipt) }
      if try fm.contentsOfDirectory(atPath: old.folder.path).isEmpty {
        try fm.removeItem(at: old.folder)
      }
    }
    if entry.active != nil, let pins = entry.hardlinks {
      try pins.release()
      entry.hardlinks = nil
    }
    entry.obsolete = nil
    try save(entry)
  }
  private func verify(_ archive: Archive, pass: Int, _ report: ProgressFn) throws {
    report(.begin("Verifying checksums", bytes: archive.bytes, pass: pass, passes: pass))
    try ensureDirectory(archive.folder)
    for (i, group) in archive.parts.enumerated() {
      for (j, part) in group.enumerated() {
        _ = try checkedPart(partURL(archive.folder, i, j), part) {
          report(.advance("Verifying checksums", $0))
        }
      }
    }
  }
  private func retire(_ entry: inout Entry, _ report: ProgressFn) throws {
    report(.status("Checking source"))
    guard let ticket = entry.retirement, let sources = entry.active, let archive = entry.archive,
      archive.trees.count == sources.count
    else { throw RoostError("Incomplete offload request.") }
    try closedApps(entry)
    let held = sources.enumerated().map { index, source in
      source.deletingLastPathComponent().appendingPathComponent(
        ".crateroost-" + ticket.uuidString + "-" + String(index))
    }
    if entry.approved != true {
      do {
        for (i, source) in sources.enumerated() {
          try Task.checkCancellation()
          if exists(source) {
            guard !exists(held[i]) else { throw RoostError("The original path is now occupied.") }
            try noOpenFiles(source)
            try fm.moveItem(at: source, to: held[i])
          }
          try noOpenFiles(held[i])
          guard try generation(held[i]) == archive.trees[i] else {
            throw RoostError("The source has changed.")
          }
        }
        try entry.hardlinks?.verifyPins()
        try entry.hardlinks?.verifyMembers(in: held)
        entry.approved = true
        try save(entry)
      } catch {
        for i in sources.indices.reversed() where exists(held[i]) && !exists(sources[i]) {
          try fm.moveItem(at: held[i], to: sources[i])
        }
        throw error
      }
    }
    try entry.hardlinks?.verifyPins()
    for i in sources.indices where exists(held[i]) {
      guard !exists(sources[i]) else { throw RoostError("The original path is now occupied.") }
      if entry.deleting != i {
        entry.deleting = i
        try save(entry)
      }
      report(.status("Removing verified source"))
      try fm.removeItem(at: held[i])
    }
    entry.approved = nil
    entry.deleting = nil
    entry.active = nil
    entry.retirement = nil
    try save(entry)
  }
  public func restore(_ id: String, external: URL?, progress: (String, Int64) -> Void) throws {
    try restore(id, external: external, reporting: { $0.notify(progress) })
  }

  public func restore(_ id: String, external: URL?, reporting report: (TransferEvent) -> Void)
    throws
  {
    var entry = try load(id)
    guard entry.active == nil, !entry.needsRecovery, entry.archive != nil else {
      throw RoostError("The package is already installed or a transfer is in progress.")
    }
    try entry.hardlinks?.verifyPins()
    var targets = entry.linkedInstallPaths ?? entry.recipe.originals
    if let external {
      try ensureDirectory(external)
      if let allowed = entry.recipe.externalFolders,
        !allowed.contains(external.standardizedFileURL.path)
      {
        throw RoostError("This install folder is not allowed.")
      }
      guard entry.allowsExternalInstall, try Place.detect(external) == .externalDisk else {
        throw RoostError("This package cannot be installed on an external drive.")
      }
      var volume = statfs()
      guard statfs(external.path, &volume) == 0 else { throw RoostError("Volume unavailable.") }
      let filesystem = withUnsafeBytes(of: &volume.f_fstypename) {
        String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
      }
      guard ["apfs", "hfs"].contains(filesystem),
        let uuid = try external.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
      else {
        throw RoostError(
          "An external installation requires an APFS or HFS+ volume with a volume ID.")
      }
      entry.installVolume = uuid
      targets = targets.enumerated().map {
        external.appendingPathComponent(
          "CrateRoost Installed/\(entry.id)/\($0.offset)/\($0.element.lastPathComponent)")
      }
    }
    for target in targets where exists(target) {
      throw RoostError("The destination is already occupied: \(target.path)")
    }
    entry.restoring = targets
    entry.restoreID = UUID()
    entry.ready = [:]
    try save(entry)
    try install(&entry, report)
  }
  private func install(_ entry: inout Entry, _ report: ProgressFn) throws {
    guard let targets = entry.restoring, let ticket = entry.restoreID, let archive = entry.archive,
      archive.parts.count == targets.count
    else { throw RoostError("Incomplete restore request.") }
    try closedApps(entry)
    func identity(_ url: URL) throws -> String {
      var s = stat()
      guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR else {
        throw RoostError("Invalid install destination.")
      }
      return "\(s.st_dev):\(s.st_ino)"
    }
    try entry.hardlinks?.verifyPins()
    // A resumed install skips components already published at their target.
    let remaining = zip(targets, archive.parts).reduce(Int64(0)) { sum, pair in
      exists(pair.0) ? sum : sum + pair.1.reduce(Int64(0)) { $0 + Int64($1.size) }
    }
    report(.begin("Restoring", bytes: remaining, pass: 1, passes: 1))
    for (i, target) in targets.enumerated() {
      let parent = target.deletingLastPathComponent()
      let origin = target.path == entry.recipe.originals[i].path
      var ancestor = parent
      while !exists(ancestor) { ancestor = ancestor.deletingLastPathComponent() }
      try ensureDirectory(ancestor)
      guard try Place.detect(ancestor) == (origin ? .internalDisk : .externalDisk) else {
        throw RoostError("The installation volume is unavailable.")
      }
      if let uuid = entry.installVolume,
        try ancestor.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString != uuid
      {
        throw RoostError("Connect the original installation volume.")
      }
      try fm.createDirectory(at: parent, withIntermediateDirectories: true)
      try ensureDirectory(parent)
      let stage = parent.appendingPathComponent(".crateroost-install-\(ticket)-\(i)")
      if exists(target) {
        guard let known = entry.ready?[String(i)], try identity(target) == known else {
          throw RoostError("The destination is already occupied: \(target.path)")
        }
        continue
      }
      if exists(stage) { try fm.removeItem(at: stage) }
      try fm.createDirectory(
        at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      var unpacked = false
      defer { if !unpacked && exists(stage) { try? fm.removeItem(at: stage) } }
      try tar(["--mac-metadata", "-xpf", "-", "-C", stage.path], writing: true) { output in
        for (j, part) in archive.parts[i].enumerated() {
          let bytes = try checkedPart(partURL(archive.folder, i, j), part)
          try writePart(bytes, to: output) { report(.advance("Restoring", $0)) }
        }
      }
      try entry.hardlinks?.reconnect(i, in: stage)
      entry.ready?[String(i)] = try identity(stage)
      try save(entry)
      unpacked = true
    }
    report(.status("Finishing installation"))
    try closedApps(entry)
    for (i, target) in targets.enumerated() {
      let stage = target.deletingLastPathComponent().appendingPathComponent(
        ".crateroost-install-" + ticket.uuidString + "-" + String(i))
      if exists(stage) {
        guard !exists(target) else {
          throw RoostError("The destination was occupied during the restore.")
        }
        try fm.moveItem(at: stage, to: target)
      }
    }
    for (i, target) in targets.enumerated() {
      guard let expected = entry.ready?[String(i)], try identity(target) == expected else {
        throw RoostError(
          "Could not verify the installation at its final location. The archive is still available."
        )
      }
    }
    try entry.hardlinks?.verifyMembers(in: targets)
    entry.installVolume = nil
    entry.active = targets
    entry.obsolete = entry.archive
    entry.archive = nil
    entry.restoring = nil
    entry.restoreID = nil
    entry.ready = nil
    try save(entry)
    report(.status("Finishing"))
    try cleanup(&entry)
  }
  public func cancelRetirement(_ id: String) throws {
    var entry = try load(id)
    guard entry.canCancelRetirement, let ticket = entry.retirement, let sources = entry.active
    else {
      throw RoostError("You can keep the installation only before the first component is removed.")
    }
    for (i, source) in sources.enumerated() {
      let held = source.deletingLastPathComponent().appendingPathComponent(
        ".crateroost-" + ticket.uuidString + "-" + String(i))
      guard !exists(held) else { throw RoostError("A component is already being removed.") }
    }
    try entry.hardlinks?.release()
    entry.hardlinks = nil
    entry.retirement = nil
    try save(entry)
  }
  public func resume(_ id: String, progress: (String, Int64) -> Void) throws {
    try resume(id, reporting: { $0.notify(progress) })
  }

  public func resume(_ id: String, reporting report: (TransferEvent) -> Void) throws {
    var entry = try load(id)
    if let staging = entry.packing, let place = entry.packingPlace {
      let parent = staging.deletingLastPathComponent()
      try ensureDirectory(parent)
      guard try Place.detect(parent) == place else {
        throw RoostError("The archive volume is unavailable.")
      }
      try entry.packingHardlinks?.release()
      if exists(staging) { try fm.removeItem(at: staging) }
      entry.packingHardlinks = nil
      entry.packing = nil
      entry.packingPlace = nil
      try save(entry)
      try self.archive(id, directory: parent, place: place, reporting: report)
      return
    }
    if entry.retirement != nil, let archive = entry.archive {
      try verify(archive, pass: 1, report)
      try retire(&entry, report)
    } else if entry.restoring != nil {
      try install(&entry, report)
    }
    report(.status("Finishing"))
    try cleanup(&entry)
  }
}
