import CoreServices
import Foundation

public enum PackageSort: String, CaseIterable {
  case name, lastUsed, size

  public func ordered(
    _ entries: [Entry], ascending: Bool, dates: [String: Date], bytes: [String: Int64]
  ) -> [Entry] {
    func precedes<T: Comparable>(_ a: T?, _ b: T?) -> Bool? {
      switch (a, b) {
      case (let a?, let b?) where a != b: return ascending ? a < b : a > b
      case (_?, nil): return true
      case (nil, _?): return false
      default: return nil
      }
    }
    return entries.sorted { lhs, rhs in
      switch self {
      case .lastUsed:
        if let result = precedes(dates[lhs.id], dates[rhs.id]) { return result }
      case .size:
        if let result = precedes(bytes[lhs.id], bytes[rhs.id]) { return result }
      case .name: break
      }
      let nameOrder = lhs.recipe.title.localizedStandardCompare(rhs.recipe.title)
      if nameOrder == .orderedSame { return lhs.id < rhs.id }
      return self == .name && !ascending
        ? nameOrder == .orderedDescending : nameOrder == .orderedAscending
    }
  }
}

extension Entry {
  public var usageLocations: [URL] {
    guard let active else { return [] }
    if id.hasPrefix("unity-"), let root = active.first,
      recipe.closeApps.contains("com.unity3d.UnityEditor5.x")
    {
      return active + [root.appendingPathComponent("Unity.app")]
    }
    return active
  }

  /// Spotlight records launches and explicit usage for indexed items. A directory can lack this attribute.
  public static func mostRecentUse(at locations: [URL]) -> Date? {
    locations.compactMap { url -> Date? in
      guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
      return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }.max()
  }

  public func sortableBytes(measurement: PackageUsage?) -> Int64? {
    if active == nil { return archive?.bytes }
    guard let measurement, !measurement.parts.isEmpty,
      measurement.parts.values.allSatisfy(\.complete)
    else { return nil }
    return measurement.bytes
  }
}
