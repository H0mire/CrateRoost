import CryptoKit
import Darwin
import Foundation

let fm = FileManager.default
let partSize = 64 * 1024 * 1024
let bufferSize = 1024 * 1024

struct Part: Codable, Equatable {
  let sha256: String
  let size: Int
}
func hex(_ hash: SHA256.Digest) -> String { hash.map { String(format: "%02x", $0) }.joined() }
func partURL(_ root: URL, _ component: Int, _ part: Int) -> URL {
  root.appendingPathComponent(String(format: "%03d-%06d.tarpart", component, part))
}
func exists(_ url: URL) -> Bool {
  var s = stat()
  return lstat(url.path, &s) == 0
}
func ensureDirectory(_ url: URL) throws {
  var s = stat()
  guard lstat(url.path, &s) == 0, (s.st_mode & S_IFMT) == S_IFDIR,
    url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path
  else {
    throw RoostError("The folder is missing or is a symbolic link: \(url.path)")
  }
}

// inode, size and nanosecond mtime/ctime detect edits while tar reads. Renaming
// the component itself changes its ctime, so omit only that root timestamp.
func generation(
  _ root: URL, sharedFiles: (([SharedFile]) -> Void)? = nil,
  estimateArchiveBytes: ((Int64) -> Void)? = nil
) throws -> String {
  var estimate: Int64 = 1024  // Two TAR end records.
  try ensureDirectory(root)
  var hash = SHA256()
  var links: [ino_t: (seen: Int, expected: Int)] = [:]
  var members: [ino_t: [String]] = [:]
  var rootInfo = stat()
  guard lstat(root.path, &rootInfo) == 0 else { throw RoostError(root.path) }
  func visit(_ path: URL, _ relative: String) throws {
    var s = stat()
    guard lstat(path.path, &s) == 0, s.st_dev == rootInfo.st_dev else {
      throw RoostError("File changed or belongs to a mounted volume: \(path.path)")
    }
    guard s.st_uid == geteuid() else {
      throw RoostError("File owned by another user: " + path.path)
    }
    let kind = s.st_mode & S_IFMT
    guard [S_IFDIR, S_IFREG, S_IFLNK].contains(kind) else {
      throw RoostError("Special file: \(path.path)")
    }
    if kind == S_IFREG && s.st_nlink > 1 {
      if sharedFiles != nil {
        members[s.st_ino, default: []].append(
          String(decoding: relative.utf8.dropFirst(), as: UTF8.self))
      }
      links[s.st_ino] = ((links[s.st_ino]?.seen ?? 0) + 1, Int(s.st_nlink))
    }
    if estimateArchiveBytes != nil {
      estimate += 512  // Base TAR header. PAX attributes can add records.
      if kind == S_IFREG && (s.st_nlink == 1 || links[s.st_ino]?.seen == 1) {
        estimate += ((s.st_size + 511) / 512) * 512
      }
    }
    let change = relative.isEmpty ? "-" : "\(s.st_ctimespec.tv_sec).\(s.st_ctimespec.tv_nsec)"
    let data =
      "\(relative.utf8.count):\(relative):\(s.st_ino):\(s.st_mode):\(s.st_size):\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec):\(change)\n"
    hash.update(data: Data(data.utf8))
    if kind == S_IFDIR {
      for name in try fm.contentsOfDirectory(atPath: path.path).sorted() {
        try visit(path.appendingPathComponent(name), relative + "/" + name)
      }
    }
  }
  try visit(root, "")
  if let sharedFiles {
    sharedFiles(
      links.compactMap { inode, counts in
        guard counts.seen < counts.expected, let paths = members[inode] else { return nil }
        return SharedFile(inode: inode, members: paths)
      }.sorted { $0.inode < $1.inode })
  }
  estimateArchiveBytes?(estimate)
  return hex(hash.finalize())
}

func tar(_ args: [String], writing: Bool, operation: (FileHandle) throws -> Void) throws {
  let process = Process()
  let data = Pipe()
  let log = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  guard fm.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
  else { throw RoostError("Temporary log unavailable.") }
  defer { try? fm.removeItem(at: log) }
  let errors = try FileHandle(forWritingTo: log)
  defer { try? errors.close() }
  process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
  process.arguments = args
  process.standardError = errors
  if writing { process.standardInput = data } else { process.standardOutput = data }
  try process.run()
  let handle = writing ? data.fileHandleForWriting : data.fileHandleForReading
  if writing {
    // A failed extractor closes stdin. Report EPIPE instead of killing the app.
    _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
  }
  do {
    try operation(handle)
    try handle.close()
  } catch {
    try? handle.close()
    if process.isRunning { process.terminate() }
    process.waitUntilExit()
    throw error
  }
  process.waitUntilExit()
  guard process.terminationStatus == 0 else {
    let detail = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    throw RoostError("tar (\(process.terminationStatus)): \(detail.suffix(1600))")
  }
}

typealias ProgressFn = (TransferEvent) -> Void
func pack(_ source: URL, into root: URL, index: Int, progress: ProgressFn) throws -> [Part] {
  var parts: [Part] = []
  try tar(["--mac-metadata", "-cf", "-", "-C", source.path, "."], writing: false) { input in
    var eof = false
    while !eof {
      var hash = SHA256()
      var count = 0
      let url = partURL(root, index, parts.count)
      guard !exists(url), fm.createFile(atPath: url.path, contents: nil) else {
        throw RoostError("Could not create the archive part.")
      }
      let output = try FileHandle(forWritingTo: url)
      defer { try? output.close() }
      while count < partSize {
        guard let block = try input.read(upToCount: min(bufferSize, partSize - count)),
          !block.isEmpty
        else {
          eof = true
          break
        }
        try Task.checkCancellation()
        try output.write(contentsOf: block)
        hash.update(data: block)
        count += block.count
        progress(.advance("Archiving", Int64(block.count)))
      }
      if count == 0 {
        try fm.removeItem(at: url)
        break
      }
      try output.synchronize()
      parts.append(Part(sha256: hex(hash.finalize()), size: count))
    }
  }
  guard !parts.isEmpty else { throw RoostError("Empty archive stream.") }
  return parts
}

// Each part is authenticated before its bytes reach the extractor.
func readPart(_ url: URL, _ part: Part, didRead: (Int64) -> Void = { _ in }) throws -> Data {
  try Task.checkCancellation()
  var s = stat()
  guard (1...partSize).contains(part.size), lstat(url.path, &s) == 0,
    (s.st_mode & S_IFMT) == S_IFREG, s.st_size == part.size
  else { throw RoostError("Archive part missing or damaged: \(url.lastPathComponent)") }
  let input = try FileHandle(forReadingFrom: url)
  defer { try? input.close() }
  var data = Data()
  data.reserveCapacity(part.size)
  while data.count < part.size {
    guard let block = try input.read(upToCount: min(bufferSize, part.size - data.count)),
      !block.isEmpty
    else { break }
    try Task.checkCancellation()
    data.append(block)
    didRead(Int64(block.count))
  }
  guard data.count == part.size, hex(SHA256.hash(data: data)) == part.sha256 else {
    throw RoostError("SHA-256 checksum mismatch: \(url.lastPathComponent)")
  }
  return data
}

// Write authenticated data in slices so a slow destination updates throughout a part.
func writePart(_ bytes: Data, to output: FileHandle, didWrite: (Int64) -> Void) throws {
  var offset = bytes.startIndex
  while offset < bytes.endIndex {
    try Task.checkCancellation()
    let end = min(offset + bufferSize, bytes.endIndex)
    try output.write(contentsOf: bytes[offset..<end])
    didWrite(Int64(end - offset))
    offset = end
  }
}
