import XCTest

@testable import RoostCore

final class TransferTests: XCTestCase {
  let fm = FileManager.default
  var scope: URL!
  var storage: URL!
  var source: URL!
  var library: Library!
  override func setUpWithError() throws {
    scope = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "CrateRoost Packages/test-" + UUID().uuidString + ".noindex")
    source = scope.appendingPathComponent("Payload")
    storage = scope.appendingPathComponent("Store")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    try fm.createDirectory(at: storage, withIntermediateDirectories: true)
    library = try Library(root: scope.appendingPathComponent("Registry"))
  }
  override func tearDownWithError() throws {
    library = nil
    try fm.removeItem(at: scope)
  }
  func register(_ sources: [URL], portable: Bool = false) throws {
    try library.register(
      Recipe(
        id: "example", title: "Test", components: sources.map(\.path),
        archives: [.internalDisk, .externalDisk, .nas], externalInstall: portable, closeApps: []))
  }
  func testMultiPartGroupRoundTrip() throws {
    let second = scope.appendingPathComponent("Support")
    try fm.createDirectory(at: second, withIntermediateDirectories: false)
    let file = source.appendingPathComponent("payload")
    let bytes = Data(repeating: 0x5a, count: partSize + 8192)
    try bytes.write(to: file)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    try fm.createSymbolicLink(
      atPath: source.appendingPathComponent("link").path, withDestinationPath: "payload")
    try Data("settings".utf8).write(to: second.appendingPathComponent("settings"))
    try register([source, second])
    try library.archive("example", directory: storage, place: .internalDisk) { _, _ in }
    let receipt = try XCTUnwrap(library.entries().first?.archive)
    XCTAssertGreaterThan(receipt.parts[0].count, 1)
    XCTAssertFalse(exists(source))
    XCTAssertFalse(exists(second))
    try library.restore("example", external: nil) { _, _ in }
    XCTAssertEqual(try Data(contentsOf: file), bytes)
    XCTAssertTrue(fm.isExecutableFile(atPath: file.path))
    XCTAssertEqual(
      try fm.destinationOfSymbolicLink(atPath: source.appendingPathComponent("link").path),
      "payload")
    XCTAssertEqual(try String(contentsOf: second.appendingPathComponent("settings")), "settings")
  }
  func testCorruptionCollisionAndRetry() throws {
    try register([source])
    try library.archive("example", directory: storage, place: .internalDisk) { _, _ in }
    let archive = try XCTUnwrap(library.entries().first?.archive)
    let part = partURL(archive.folder, 0, 0)
    let good = try Data(contentsOf: part)
    try fm.createDirectory(at: source, withIntermediateDirectories: false)
    XCTAssertThrowsError(try library.restore("example", external: nil) { _, _ in })
    try fm.removeItem(at: source)
    var damaged = good
    damaged[0] ^= 0xff
    try damaged.write(to: part)
    XCTAssertThrowsError(try library.restore("example", external: nil) { _, _ in })
    XCTAssertFalse(exists(source))
    try good.write(to: part)
    try library.resume("example") { _, _ in }
    XCTAssertTrue(exists(source))
  }
  func testRejectNestedArchiveAndDisallowedVolume() throws {
    try register([source])
    XCTAssertThrowsError(
      try library.archive("example", directory: source, place: .internalDisk) { _, _ in })
    XCTAssertThrowsError(
      try library.archive("example", directory: storage, place: .nas) { _, _ in })
    XCTAssertTrue(exists(source))
    XCTAssertThrowsError(try Library(root: scope.appendingPathComponent("Registry")))
  }
  func testOpenFileKeepsOriginalAndCanResume() throws {
    let path = source.appendingPathComponent("document")
    try Data("work".utf8).write(to: path)
    try register([source])
    let handle = try FileHandle(forReadingFrom: path)
    XCTAssertThrowsError(
      try library.archive("example", directory: storage, place: .internalDisk) { _, _ in })
    XCTAssertTrue(exists(path))
    XCTAssertTrue(try XCTUnwrap(library.entries().first).needsRecovery)
    try handle.close()
    library = nil
    library = try Library(root: scope.appendingPathComponent("Registry"))
    try library.resume("example") { _, _ in }
    XCTAssertFalse(exists(path))
    try library.restore("example", external: nil) { _, _ in }
    XCTAssertEqual(try String(contentsOf: path), "work")
  }

  func testConcurrentEditIsRetained() throws {
    let file = source.appendingPathComponent("changing")
    try Data("first".utf8).write(to: file)
    try register([source])
    var modified = false
    XCTAssertThrowsError(
      try library.archive("example", directory: storage, place: .internalDisk) { phase, _ in
        if phase == "Archivieren" && !modified {
          modified = true
          do { try Data("second".utf8).write(to: file) } catch {
            XCTFail(error.localizedDescription)
          }
        }
      })
    XCTAssertTrue(modified)
    XCTAssertEqual(try String(contentsOf: file), "second")
    XCTAssertFalse(try XCTUnwrap(library.entries().first).needsRecovery)
  }

  func testFixedArchiveFolders() throws {
    var recipe = Recipe(
      id: "fixed", title: "Fixed", components: [source.path],
      archives: [.internalDisk], externalInstall: false, closeApps: [])
    recipe.archiveFolders = ["internalDisk": [storage.path]]
    try library.register(recipe)
    XCTAssertThrowsError(
      try library.archive("fixed", directory: scope, place: .internalDisk) { _, _ in })
    try library.archive("fixed", directory: storage, place: .internalDisk) { _, _ in }
    XCTAssertThrowsError(try library.restore("fixed", external: storage) { _, _ in })
    try library.restore("fixed", external: nil) { _, _ in }
  }

  func testSharedInodeAcrossComponentsAndOutsideSurvivesRelocationAndRestart() throws {
    let second = scope.appendingPathComponent("Second")
    try fm.createDirectory(at: second, withIntermediateDirectories: false)
    let inside = source.appendingPathComponent("inside")
    let other = second.appendingPathComponent("other")
    let alias = source.appendingPathComponent("alias")
    let outside = scope.appendingPathComponent("not-the-same-name")
    let renamed = scope.appendingPathComponent("renamed")
    try Data("shared".utf8).write(to: inside)
    for url in [alias, other, outside] { try fm.linkItem(at: inside, to: url) }
    try register([source, second], portable: true)
    try library.archive("example", directory: storage, place: .internalDisk) { _, _ in }
    let entry = try XCTUnwrap(library.entries().first)
    let pins = try XCTUnwrap(entry.hardlinks)
    XCTAssertFalse(entry.allowsExternalInstall)
    XCTAssertFalse(exists(source))
    XCTAssertFalse(exists(second))
    try fm.moveItem(at: outside, to: renamed)
    let writer = try FileHandle(forWritingTo: renamed)
    try writer.write(contentsOf: Data("newest".utf8))
    try writer.close()
    try library.archive("example", directory: scope, place: .internalDisk) { _, _ in }
    library = nil
    library = try Library(root: scope.appendingPathComponent("Registry"))
    try library.restore("example", external: nil) { _, _ in }
    var live = stat()
    XCTAssertEqual(lstat(renamed.path, &live), 0)
    XCTAssertEqual(live.st_nlink, 4)
    for member in [inside, alias, other] {
      var s = stat()
      XCTAssertEqual(lstat(member.path, &s), 0)
      XCTAssertEqual(s.st_ino, live.st_ino)
      XCTAssertEqual(s.st_dev, live.st_dev)
      XCTAssertEqual(try String(contentsOf: member), "newest")
    }
    for i in pins.components.keys { XCTAssertFalse(exists(try pins.directory(i))) }
  }

  func testReplacedPinPreservesArchiveAndCanRetry() throws {
    let file = source.appendingPathComponent("inside")
    let outside = scope.appendingPathComponent("outside")
    try Data("shared".utf8).write(to: file)
    try fm.linkItem(at: file, to: outside)
    try register([source])
    try library.archive("example", directory: storage, place: .internalDisk) { _, _ in }
    let entry = try XCTUnwrap(library.entries().first)
    let pins = try XCTUnwrap(entry.hardlinks)
    let inode = try XCTUnwrap(pins.components[0]?.files.first?.inode)
    let pin = try pins.directory(0).appendingPathComponent(String(inode))
    try fm.removeItem(at: pin)
    try Data("different".utf8).write(to: pin)
    XCTAssertThrowsError(try library.restore("example", external: nil) { _, _ in })
    XCTAssertFalse(exists(source))
    XCTAssertTrue(exists(try XCTUnwrap(entry.archive?.folder)))
    XCTAssertEqual(try String(contentsOf: pin), "different")
    try fm.removeItem(at: pin)
    try fm.linkItem(at: outside, to: pin)
    try library.restore("example", external: nil) { _, _ in }
    XCTAssertFalse(exists(pin))
    XCTAssertEqual(try String(contentsOf: file), "shared")
  }

  func testCancelledRetirementReleasesPins() throws {
    let file = source.appendingPathComponent("inside")
    let outside = scope.appendingPathComponent("outside")
    try Data("shared".utf8).write(to: file)
    try fm.linkItem(at: file, to: outside)
    try register([source])
    let handle = try FileHandle(forReadingFrom: file)
    XCTAssertThrowsError(
      try library.archive("example", directory: storage, place: .internalDisk) { _, _ in })
    try handle.close()
    let pins = try XCTUnwrap(library.entries().first?.hardlinks)
    try library.cancelRetirement("example")
    XCTAssertFalse(exists(try pins.directory(0)))
    XCTAssertNil(try library.entries().first?.hardlinks)
    var s = stat()
    XCTAssertEqual(lstat(file.path, &s), 0)
    XCTAssertEqual(s.st_nlink, 2)
  }

  func testResumeAfterInterruptedPinCreation() throws {
    let member = source.appendingPathComponent("member")
    let outside = scope.appendingPathComponent("outside")
    try Data("shared".utf8).write(to: member)
    try fm.linkItem(at: member, to: outside)
    try register([source])
    var entry = try XCTUnwrap(library.entries().first)
    var s = stat()
    XCTAssertEqual(lstat(member.path, &s), 0)
    var pins = HardlinkSet(id: UUID(), sources: [source])
    let volume = try XCTUnwrap(
      source.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
    pins.components[0] = .init(volume: volume, files: [.init(inode: s.st_ino, members: ["member"])])
    let partial = storage.appendingPathComponent("partial.roost")
    try fm.createDirectory(at: partial, withIntermediateDirectories: false)
    entry.packing = partial
    entry.packingPlace = .internalDisk
    entry.packingHardlinks = pins
    try library.save(entry)
    try pins.pin()
    library = nil
    library = try Library(root: scope.appendingPathComponent("Registry"))
    try library.resume("example") { _, _ in }
    XCTAssertFalse(exists(try pins.directory(0)))
    XCTAssertFalse(exists(partial))
    try library.restore("example", external: nil) { _, _ in }
    XCTAssertEqual(lstat(member.path, &s), 0)
    XCTAssertEqual(s.st_nlink, 2)
  }

  func testNASPreferenceRejectsLocalDirectory() throws {
    XCTAssertThrowsError(try NASArchiveFolder.bookmark(for: storage))
    let local = try storage.bookmarkData()
    XCTAssertThrowsError(try NASArchiveFolder.resolve(local))
  }

  func testMountedVolumeRoundTrip() throws {
    let env = ProcessInfo.processInfo.environment
    guard let external = env["ROOST_TEST_EXTERNAL"], let nas = env["ROOST_TEST_NAS"] else {
      throw XCTSkip("Two test volumes required")
    }
    let token = "CrateRoost-Test-" + UUID().uuidString + ".noindex"
    let ext = URL(fileURLWithPath: external).appendingPathComponent(token)
    let remote = URL(fileURLWithPath: nas).appendingPathComponent(token)
    try fm.createDirectory(at: ext, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: ext) }
    try fm.createDirectory(at: remote, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: remote) }
    let bookmark = try NASArchiveFolder.bookmark(for: remote)
    let target = try NASArchiveFolder.resolve(bookmark)
    XCTAssertEqual(target.path, remote.path)
    XCTAssertEqual(NASArchiveFolder.displayPath(bookmark), remote.path)
    XCTAssertTrue(NASArchiveFolder.isAllowed(bookmark, folders: nil))
    XCTAssertTrue(NASArchiveFolder.isAllowed(bookmark, folders: [remote.path]))
    XCTAssertFalse(NASArchiveFolder.isAllowed(bookmark, folders: [ext.path]))
    for i in 0..<160 {
      try Data("file \(i)".utf8).write(to: source.appendingPathComponent(String(i)))
    }
    try register([source], portable: true)
    try library.archive("example", directory: target, place: .nas) { _, _ in }
    let old = try XCTUnwrap(library.entries().first?.archive)
    try library.archive("example", directory: ext, place: .externalDisk) { _, _ in }
    XCTAssertFalse(exists(partURL(old.folder, 0, 0)))
    try library.restore("example", external: ext) { _, _ in }
    let installed = try XCTUnwrap(library.entries().first?.active?.first)
    XCTAssertEqual(try fm.contentsOfDirectory(atPath: installed.path).count, 160)
    try library.archive("example", directory: target, place: .nas) { _, _ in }
    try library.restore("example", external: nil) { _, _ in }
    XCTAssertEqual(try String(contentsOf: source.appendingPathComponent("88")), "file 88")

    let file = source.appendingPathComponent("88")
    let alias = scope.appendingPathComponent("outside")
    try fm.linkItem(at: file, to: alias)
    try library.archive("example", directory: target, place: .nas) { _, _ in }
    XCTAssertThrowsError(try library.restore("example", external: ext) { _, _ in })
    try library.restore("example", external: nil) { _, _ in }
    var a = stat()
    var b = stat()
    XCTAssertEqual(lstat(file.path, &a), 0)
    XCTAssertEqual(lstat(alias.path, &b), 0)
    XCTAssertEqual(a.st_ino, b.st_ino)
    XCTAssertEqual(a.st_nlink, 2)
  }
}

extension TransferTests {
  func testResourceForkAndHardLinksSurviveRestore() throws {
    let file = source.appendingPathComponent("original")
    let linked = source.appendingPathComponent("second-name")
    try Data("data".utf8).write(to: file)
    let fork = URL(fileURLWithPath: file.path + "/..namedfork/rsrc")
    let bytes = Data("resource".utf8)
    try bytes.write(to: fork)
    try fm.linkItem(at: file, to: linked)
    try register([source])
    try library.archive("example", directory: storage, place: .internalDisk) { _, _ in }
    try library.restore("example", external: nil) { _, _ in }
    XCTAssertEqual(try Data(contentsOf: fork), bytes)
    let a = try fm.attributesOfItem(atPath: file.path)
    let b = try fm.attributesOfItem(atPath: linked.path)
    XCTAssertEqual(a[.systemFileNumber] as? NSNumber, b[.systemFileNumber] as? NSNumber)
  }

  func testSecondBusyComponentRollsBackWholeGroup() throws {
    let second = scope.appendingPathComponent("Second")
    try fm.createDirectory(at: second, withIntermediateDirectories: false)
    let file = second.appendingPathComponent("open-file")
    try Data([1]).write(to: file)
    try register([source, second])
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    XCTAssertThrowsError(
      try library.archive("example", directory: storage, place: .internalDisk) { _, _ in })
    XCTAssertTrue(exists(source))
    XCTAssertTrue(exists(file))
    try library.cancelRetirement("example")
    XCTAssertFalse(try XCTUnwrap(library.entries().first).needsRecovery)
  }
}
