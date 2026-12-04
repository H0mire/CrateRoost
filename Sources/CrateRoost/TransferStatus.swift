import RoostCore
import SwiftUI

struct TransferStatus: View {
  let meter: TransferMeter

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let fraction = meter.fraction {
        HStack {
          Text(meter.title)
          Spacer()
          Text(fraction.formatted(.percent.precision(.fractionLength(0))))
        }
        ProgressView(value: fraction).accessibilityLabel("Transferfortschritt")
        TimelineView(.periodic(from: .now, by: 1)) { _ in
          let rates = meter.rates(at: ProcessInfo.processInfo.systemUptime)
          let rate =
            rates.bytesPerSecond.map {
              ($0 / 1_000_000).formatted(.number.precision(.fractionLength(1))) + " MB/s"
            } ?? "– MB/s"
          let remaining = rates.secondsRemaining.map {
            Duration.seconds(ceil($0)).formatted(
              .units(
                allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
          }
          ViewThatFits(in: .horizontal) {
            HStack {
              Text(formatBytes(meter.bytes) + " · " + rate)
              Spacer()
              Text(remaining.map { "Noch ca. " + $0 } ?? "Restzeit wird ermittelt …")
            }
            VStack(alignment: .leading) {
              Text(formatBytes(meter.bytes) + " · " + rate)
              Text(remaining.map { "Noch ca. " + $0 } ?? "Restzeit wird ermittelt …")
            }
          }
        }.font(.callout).foregroundStyle(.secondary)
      } else {
        HStack {
          ProgressView().controlSize(.small)
          Text(meter.title)
        }
      }
    }.monospacedDigit()
  }
}
