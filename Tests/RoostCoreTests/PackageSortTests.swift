import XCTest

@testable import RoostCore

final class PackageSortTests: XCTestCase {
  private func entry(_ id: String, _ name: String) -> Entry {
    Entry(
      recipe: Recipe(
        id: id, title: name, components: ["/Applications/" + name],
        archives: [.nas], externalInstall: false, closeApps: []))
  }

  func testNaturalNamesAndStableTies() {
    let list = [entry("b", "Modell 10"), entry("z", "Modell 2"), entry("a", "Modell 2")]
    XCTAssertEqual(
      PackageSort.name.ordered(list, ascending: true, dates: [:], bytes: [:]).map(\.id),
      ["a", "z", "b"])
    XCTAssertEqual(
      PackageSort.name.ordered(list, ascending: false, dates: [:], bytes: [:]).map(\.id),
      ["b", "a", "z"])
  }

  func testMissingValuesAlwaysFollowMeasuredValues() {
    let list = [entry("new", "Z"), entry("missing", "A"), entry("old", "B")]
    let bytes: [String: Int64] = ["old": 0, "new": 9]
    let dates = bytes.mapValues { Date(timeIntervalSince1970: Double($0)) }
    for sort in [PackageSort.size, .lastUsed] {
      XCTAssertEqual(
        sort.ordered(list, ascending: false, dates: dates, bytes: bytes).map(\.id),
        ["new", "old", "missing"])
      XCTAssertEqual(
        sort.ordered(list, ascending: true, dates: dates, bytes: bytes).map(\.id),
        ["old", "new", "missing"])
    }
  }

  func testSortSizeDistinguishesOfflineSourcesAndArchives() {
    var item = entry("data", "Data")
    var usage = PackageUsage()
    usage.parts["/Applications/Data"] = DirectoryUsage.measure(
      URL(fileURLWithPath: "/nonexistent-" + UUID().uuidString))
    XCTAssertNil(item.sortableBytes(measurement: usage))
    item.active = nil
    item.archive = Archive(
      folder: URL(fileURLWithPath: "/Volumes/offline"), place: .nas, parts: [], trees: [], bytes: 42
    )
    XCTAssertEqual(item.sortableBytes(measurement: nil), 42)
    XCTAssertTrue(item.usageLocations.isEmpty)
  }

  func testOlderEntriesDecodeWithoutUsageAndArchivedDatePersists() throws {
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    var item = entry("data", "Data")
    XCTAssertNil(try decoder.decode(Entry.self, from: encoder.encode(item)).lastUsedBeforeArchive)
    item.lastUsedBeforeArchive = Date(timeIntervalSince1970: 12345)
    item.active = nil
    XCTAssertEqual(
      try decoder.decode(Entry.self, from: encoder.encode(item)).lastUsedBeforeArchive,
      item.lastUsedBeforeArchive)
  }
}
