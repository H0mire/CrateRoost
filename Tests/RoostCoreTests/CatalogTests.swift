import XCTest

@testable import RoostCore

final class CatalogTests: XCTestCase {
  private let fm = FileManager.default
  private var root: URL!

  override func setUpWithError() throws {
    root = fm.homeDirectoryForCurrentUser.appendingPathComponent(
      "CrateRoost Packages/catalog-" + UUID().uuidString + ".noindex")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try fm.removeItem(at: root)
  }

  @discardableResult
  private func bundle(_ filename: String, _ id: String) throws -> URL {
    let path = root.appendingPathComponent(filename)
    let contents = path.appendingPathComponent("Contents")
    let macOS = contents.appendingPathComponent("MacOS")
    try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
    let info = [
      "CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleExecutable": "player",
    ]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    let binary = macOS.appendingPathComponent("player")
    try Data([1]).write(to: binary)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    return path
  }

  func testDiscoveryChecksBundleAndExecutable() throws {
    let vlc = try bundle("VLC.app", "org.videolan.vlc")
    try bundle("IINA.app", "different.app")
    let obs = try bundle("OBS.app", "com.obsproject.obs-studio")
    try fm.removeItem(at: obs.appendingPathComponent("Contents/MacOS/player"))
    let elsewhere = try bundle("Relocated.app", "org.gimp.gimp")
    try fm.createSymbolicLink(
      at: root.appendingPathComponent("GIMP.app"), withDestinationURL: elsewhere)
    try bundle("Android Studio.app", "com.google.android.studio")
    let recipes = Recipe.applications(in: root)
    XCTAssertEqual(Set(recipes.map(\.title)), ["VLC", "Android Studio"])
    let player = try XCTUnwrap(recipes.first { $0.title == "VLC" })
    XCTAssertEqual(player.components, [vlc.path])
    XCTAssertTrue(player.externalInstall)
    XCTAssertEqual(player.closeApps, ["org.videolan.vlc"])
    XCTAssertFalse(try XCTUnwrap(recipes.first { $0.title == "Android Studio" }).externalInstall)
  }

  func testDiscoveryPreservesExistingRegistrationsAndArchive() throws {
    let player = try bundle("VLC.app", "org.videolan.vlc")
    let gimp = try bundle("GIMP.app", "org.gimp.gimp")
    let library = try Library(root: root.appendingPathComponent("Registry"))
    let manual = Recipe(
      id: "my-player", title: "My Player", components: [player.path],
      archives: [.nas], externalInstall: false, closeApps: [])
    try library.register(manual)
    let detected = Recipe.applications(in: root)
    // A prior imported registration represents the archived app without consulting running apps.
    let prior = Recipe(
      id: "org.gimp.gimp", title: "GIMP", components: [gimp.path],
      archives: [.internalDisk], externalInstall: false, closeApps: [])
    try library.register(prior)
    let store = root.appendingPathComponent("Store")
    try fm.createDirectory(at: store, withIntermediateDirectories: false)
    try library.archive("org.gimp.gimp", directory: store, place: .internalDisk) { _, _ in }
    XCTAssertEqual(try library.registerDiscovered(detected), [])
    let entries = try library.entries()
    XCTAssertEqual(Set(entries.map(\.id)), ["my-player", "org.gimp.gimp"])
    XCTAssertEqual(entries.first { $0.id == manual.id }?.recipe, manual)
    XCTAssertNotNil(entries.first { $0.id == "org.gimp.gimp" }?.archive)
  }

  func testStoredCatalogTextLoadsInEnglishWithoutInstalledComponents() throws {
    let library = try Library(root: root.appendingPathComponent("Registry"))
    func stored(_ path: String, _ title: String, _ note: String, id: String? = nil) throws -> Entry
    {
      var recipe = Recipe(
        id: id ?? DataCatalog.identifier(for: path), title: title, components: [path],
        archives: [.nas], externalInstall: false, closeApps: [])
      recipe.scopeNote = note
      var entry = Entry(recipe: recipe)
      entry.active = nil
      try library.save(entry)
      return try XCTUnwrap(library.entries().first { $0.id == recipe.id })
    }
    let path = "~/.rustup/toolchains/example"
    let note =
      "Eigenständiges Datenpaket. Erkannt an bin/rustc und lib/rustlib/components. Rückkehr an den ursprünglichen Pfad."
    let rust = try stored(path, "Rust-Toolchain · example", note)
    XCTAssertEqual(rust.recipe.title, "Rust toolchain · example")
    XCTAssertEqual(
      rust.recipe.scopeNote,
      "Standalone data package identified by bin/rustc and lib/rustlib/components. Restores to its original path."
    )
    XCTAssertEqual(rust.recipe.components, [path])
    XCTAssertNil(rust.active)

    let brew = try stored(
      "/opt/homebrew/Cellar/llvm/19", "Homebrew · llvm · 19",
      "Installierter Homebrew-Keg am festen Versionspfad. Verlinkte Befehle und abhängige Programme benötigen ihn. Vor dem Auslagern alle Nutzer beenden. Eine Neuinstallation oder Aktualisierung kann den Rückkehrpfad belegen. Laut lokalen Installationsbelegen verwendet von example-tool."
    )
    XCTAssertTrue(
      brew.recipe.scopeNote?.hasSuffix(
        "Local installation receipts list these dependents: example-tool.") == true)
    let app = try stored(
      "/Applications/Docker.app", "Docker Desktop",
      "Programmpaket mit seinen eingebetteten Komponenten.", id: "com.docker.docker")
    XCTAssertEqual(app.recipe.scopeNote, "Includes the app bundle and its embedded components.")

    let custom = try stored(path, "My SDK", "My project notes")
    XCTAssertEqual(custom.recipe.title, "My SDK")
    XCTAssertEqual(custom.recipe.scopeNote, "My project notes")
    let imported = try stored(path, "Rust-Toolchain · example", note, id: "custom-toolchain")
    XCTAssertEqual(imported.recipe.title, "Rust-Toolchain · example")
    XCTAssertEqual(imported.recipe.scopeNote, note)
  }

  func testVLCCopyRestoresAndRunsOnExternalVolume() throws {
    let source = URL(fileURLWithPath: "/Applications/VLC.app")
    let env = ProcessInfo.processInfo.environment
    guard let external = env["ROOST_TEST_EXTERNAL"], let nas = env["ROOST_TEST_NAS"],
      fm.fileExists(atPath: source.path)
    else {
      throw XCTSkip("VLC and two mounted test volumes required")
    }
    let folder = "CrateRoost-Test-" + UUID().uuidString + ".noindex"
    let install = URL(fileURLWithPath: external).appendingPathComponent(folder)
    let store = URL(fileURLWithPath: nas).appendingPathComponent(folder)
    try fm.createDirectory(at: install, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: install) }
    try fm.createDirectory(at: store, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: store) }
    try fm.copyItem(at: source, to: root.appendingPathComponent("VLC.app"))
    let library = try Library(root: root.appendingPathComponent("Registry"))
    let recipe = try XCTUnwrap(Recipe.applications(in: root).first)
    try library.register(recipe)
    try library.archive(recipe.id, directory: store, place: .nas) { _, _ in }
    try library.restore(recipe.id, external: install) { _, _ in }
    let restored = try XCTUnwrap(library.entries().first?.active?.first)
    XCTAssertTrue(restored.path.hasPrefix(install.path + "/"))
    for (binary, arguments) in [
      (URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", "--strict", restored.path]),
      (restored.appendingPathComponent("Contents/MacOS/VLC"), ["--version"]),
    ] {
      let process = Process()
      process.executableURL = binary
      process.arguments = arguments
      process.standardOutput = FileHandle.nullDevice
      try process.run()
      process.waitUntilExit()
      XCTAssertEqual(process.terminationStatus, 0)
    }
  }
}
