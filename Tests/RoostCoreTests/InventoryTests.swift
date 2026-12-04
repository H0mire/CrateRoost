import XCTest

@testable import RoostCore

final class InventoryTests: XCTestCase {
  let fm = FileManager.default
  var root: URL!
  override func setUpWithError() throws {
    root = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "CrateRoost Packages/measure-" + UUID().uuidString + ".noindex")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
  }
  override func tearDownWithError() throws { try fm.removeItem(at: root) }

  func testSparseAllocationHardLinksAndCacheDetection() throws {
    let dir = root.appendingPathComponent("contents")
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    let file = dir.appendingPathComponent("disk")
    try Data(repeating: 3, count: 16_384).write(to: file)
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: 32 * 1024 * 1024)
    try handle.close()
    let first = DirectoryUsage.measure(dir)
    XCTAssertNil(first.issue)
    XCTAssertLessThan(first.bytes, 1_000_000)
    try fm.linkItem(at: file, to: dir.appendingPathComponent("same"))
    XCTAssertEqual(DirectoryUsage.measure(dir).bytes, first.bytes)
    try fm.linkItem(at: file, to: root.appendingPathComponent("outside"))
    XCTAssertNil(DirectoryUsage.measure(dir).issue)
    try fm.createDirectory(
      at: dir.appendingPathComponent("GPUCache"), withIntermediateDirectories: false)
    XCTAssertTrue(DirectoryUsage.measure(dir).containsCache)
    let alias = root.appendingPathComponent("link")
    try fm.createSymbolicLink(at: alias, withDestinationURL: dir)
    XCTAssertNotNil(DirectoryUsage.measure(alias).issue)
  }

  func testLibraryTotalsCountSharedFilesOnceBetweenEligiblePackages() throws {
    let a = root.appendingPathComponent("a")
    let b = root.appendingPathComponent("b")
    for folder in [a, b] { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
    let file = a.appendingPathComponent("data")
    try Data(repeating: 3, count: 32_768).write(to: file)
    try fm.linkItem(at: file, to: b.appendingPathComponent("alias"))
    let packages = [a, b].map { dir in
      PackageUsage.measure(
        Entry(
          recipe: Recipe(
            id: dir.lastPathComponent, title: "Test", components: [dir.path], archives: [.nas],
            externalInstall: false, closeApps: [])))
    }
    let total = InventoryTotals(packages)
    XCTAssertEqual(total.blockedCount, 0)
    XCTAssertEqual(total.eligibleCount, 2)
    XCTAssertEqual(total.eligible, total.measured)
    XCTAssertGreaterThan(packages[0].sharedFileBytes, 0)
    XCTAssertEqual(total.measured, DirectoryUsage.measure(root).bytes)
  }

  func testReferencedSizesStayOutsideManagedBytes() {
    var usage = PackageUsage()
    var part = DirectoryUsage()
    part.bytes = 3
    usage.parts["/Applications/Sample.app"] = part
    let sdk = URL(fileURLWithPath: "/Volumes/SSD/sdk")
    XCTAssertEqual(
      usage.includingReferences([(sdk, 18), (sdk.appendingPathComponent("tools"), 2)]), 21)
    XCTAssertNil(usage.includingReferences([(sdk, nil)]))
    XCTAssertEqual(InventoryTotals([usage]).measured, 3)
  }

  func testSparseVirtualDiskRoundTrip() throws {
    let source = root.appendingPathComponent("vm")
    let store = root.appendingPathComponent("store")
    try fm.createDirectory(at: source, withIntermediateDirectories: false)
    try fm.createDirectory(at: store, withIntermediateDirectories: false)
    let file = source.appendingPathComponent("disk.raw")
    try Data([42]).write(to: file)
    let size: UInt64 = 128 * 1024 * 1024
    let writer = try FileHandle(forWritingTo: file)
    try writer.seek(toOffset: size - 1)
    try writer.write(contentsOf: Data([77]))
    try writer.close()
    let library = try Library(root: root.appendingPathComponent("registry"))
    try library.register(
      Recipe(
        id: "vm", title: "VM", components: [source.path], archives: [.internalDisk],
        externalInstall: false, closeApps: []))
    try library.archive("vm", directory: store, place: .internalDisk) { _, _ in }
    XCTAssertLessThan(try XCTUnwrap(try library.entries().first?.archive?.bytes), 1_000_000)
    try library.restore("vm", external: nil) { _, _ in }
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    XCTAssertEqual(try handle.seekToEnd(), size)
    try handle.seek(toOffset: size - 1)
    XCTAssertEqual(try handle.read(upToCount: 1), Data([77]))
    XCTAssertLessThan(DirectoryUsage.measure(source).bytes, 1_000_000)
  }

  func testMarkerDiscoveryAndInternalFixedPath() throws {
    let path = root.appendingPathComponent(".rustup/toolchains/example")
    for marker in ["bin/rustc", "lib/rustlib/components"] {
      let file = path.appendingPathComponent(marker)
      try fm.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("test".utf8).write(to: file)
    }
    try fm.createDirectory(
      at: path.deletingLastPathComponent().appendingPathComponent("empty"),
      withIntermediateDirectories: false)
    let recipes = DataCatalog.installed(home: root).filter { $0.title.hasPrefix("Rust toolchain") }
    let item = try XCTUnwrap(recipes.first)
    XCTAssertEqual(recipes.count, 1)
    XCTAssertEqual(item.components, ["~/.rustup/toolchains/example"])
    XCTAssertFalse(item.allowsExternalInstall)
    XCTAssertTrue(DataCatalog.permits(path, home: root))
    XCTAssertFalse(DataCatalog.permits(path.deletingLastPathComponent(), home: root))
  }

  func testSupportSelectionAndRemovalSurviveReopen() throws {
    let bundleID = "org.crateroost.test." + UUID().uuidString.lowercased()
    let app = root.appendingPathComponent("Test.app")
    let contents = app.appendingPathComponent("Contents")
    try fm.createDirectory(at: contents, withIntermediateDirectories: true)
    try PropertyListEncoder().encode(["CFBundleIdentifier": bundleID]).write(
      to: contents.appendingPathComponent("Info.plist"))
    let support = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Application Support/" + bundleID)
    try fm.createDirectory(at: support, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: support) }
    try Data([1]).write(to: support.appendingPathComponent("profile"))
    let recipe = Recipe(
      id: bundleID, title: "Test", components: [app.path], archives: [.internalDisk],
      externalInstall: true, closeApps: [bundleID])
    var library: Library? = try Library(root: root.appendingPathComponent("registry"))
    try library!.register(recipe)
    XCTAssertFalse(recipe.relatedData(reserved: [support]).contains { $0.selectable })
    try library!.setSupport(support, included: true, for: bundleID)
    library = nil
    library = try Library(root: root.appendingPathComponent("registry"))
    let updated = try XCTUnwrap(try library!.entries().first)
    XCTAssertEqual(updated.active?.count, 2)
    XCTAssertFalse(updated.recipe.allowsExternalInstall)
    try fm.createDirectory(
      at: support.appendingPathComponent("Caches"), withIntermediateDirectories: false)
    XCTAssertFalse(recipe.relatedData(reserved: []).contains { $0.selectable })
    XCTAssertThrowsError(
      try library!.archive(bundleID, directory: root, place: .internalDisk) { _, _ in })
    try library!.setSupport(support, included: false, for: bundleID)
    XCTAssertTrue(try XCTUnwrap(try library!.entries().first).recipe.allowsExternalInstall)
  }
}
