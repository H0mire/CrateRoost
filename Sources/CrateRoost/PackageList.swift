import RoostCore
import SwiftUI

struct PackageList: View {
  @ObservedObject var model: Catalog
  @AppStorage("packageSort") private var sort = PackageSort.name
  @AppStorage("packageSortAscending") private var ascending = true
  @Environment(\.scenePhase) private var scenePhase
  @State private var spotlightDates: [String: Date] = [:]
  @State private var readingDates = false

  private var usageQuery: [String: [URL]] {
    guard sort == .lastUsed, scenePhase == .active else { return [:] }
    return Dictionary(
      uniqueKeysWithValues: model.entries.filter { !$0.usageLocations.isEmpty }.map {
        ($0.id, $0.usageLocations)
      })
  }

  var body: some View {
    let dates = Dictionary(
      uniqueKeysWithValues: model.entries.compactMap { entry -> (String, Date)? in
        let live = entry.active == nil ? nil : spotlightDates[entry.id]
        guard let date = [live, entry.lastUsedBeforeArchive].compactMap({ $0 }).max() else {
          return nil
        }
        return (entry.id, date)
      })
    let bytes = Dictionary(
      uniqueKeysWithValues: model.entries.compactMap { entry in
        entry.sortableBytes(measurement: model.sizes[entry.id]).map { (entry.id, $0) }
      })
    let query = usageQuery
    List(selection: $model.selection) {
      Section("Packages") {
        ForEach(sort.ordered(model.entries, ascending: ascending, dates: dates, bytes: bytes)) {
          entry in
          Label {
            VStack(alignment: .leading, spacing: 2) {
              Text(entry.recipe.title).lineLimit(1)
              if sort == .size {
                Text(
                  bytes[entry.id].map(formatBytes)
                    ?? (model.measuring ? "Measuring…" : "Size unknown")
                )
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
              } else if sort == .lastUsed {
                Text(
                  dates[entry.id]?.formatted(dateStyle)
                    ?? (readingDates ? "Checking usage…" : "Last use unknown")
                )
                .font(.caption).foregroundStyle(.secondary)
              }
            }
          } icon: {
            Image(systemName: entry.active == nil ? "archivebox" : "shippingbox")
          }
          .tag(entry.id)
        }
      }
    }
    .safeAreaInset(edge: .top, spacing: 0) {
      HStack {
        Picker(
          "Sort by",
          selection: Binding(
            get: { sort },
            set: { newValue in
              if sort != newValue {
                sort = newValue
                ascending = newValue == .name
              }
            })
        ) {
          Text("Name").tag(PackageSort.name)
          Text("Last used").tag(PackageSort.lastUsed)
          Text("Size").tag(PackageSort.size)
        }.pickerStyle(.menu)
        Button {
          ascending.toggle()
        } label: {
          Image(systemName: ascending ? "arrow.up" : "arrow.down")
        }.buttonStyle(.borderless)
          .accessibilityLabel("Reverse sort order")
          .accessibilityValue(ascending ? "Ascending" : "Descending")
          .help(
            ascending ? "Ascending · Reverse sort order" : "Descending · Reverse sort order")
      }.padding(.horizontal, 12).padding(.vertical, 7).background(.bar)
    }
    .task(id: query) {
      guard !query.isEmpty else {
        readingDates = false
        return
      }
      readingDates = true
      let values = await Task.detached(priority: .utility) {
        query.compactMapValues(Entry.mostRecentUse(at:))
      }.value
      guard !Task.isCancelled else { return }
      spotlightDates = values
      readingDates = false
    }
  }
}
