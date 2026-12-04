import Foundation

public enum TransferEvent {
  case status(String)
  case begin(String, bytes: Int64, pass: Int, passes: Int)
  case advance(String, Int64)

  func notify(_ progress: (String, Int64) -> Void) {
    switch self {
    case .begin: break
    case .status(let title): progress(title, 0)
    case .advance(let title, let bytes): progress(title, bytes)
    }
  }
}

public struct TransferMeter {
  public private(set) var title = "Vorbereiten"
  public private(set) var bytes: Int64 = 0
  private var total: Int64 = 0
  private var pass = 1
  private var passes = 1
  private var lastByteTime: TimeInterval?
  private var samples: [(time: TimeInterval, bytes: Int64)] = []

  public init() {}

  public mutating func record(_ event: TransferEvent, at time: TimeInterval) {
    switch event {
    case .status(let name):
      self = Self()
      title = name
    case .begin(let name, let size, let index, let count):
      self = Self()
      title = name
      total = size
      pass = index
      passes = count
      samples = [(time, 0)]
    case .advance(_, let delta):
      lastByteTime = time
      bytes += delta
      if let last = samples.last, time - last.time >= 0.25 {
        samples.append((time, bytes))
        while samples.count > 1, samples[1].time <= time - 6 { samples.removeFirst() }
      }
    }
  }

  public var fraction: Double? {
    guard total > 0 else { return nil }
    return (Double(pass - 1) + min(1, Double(bytes) / Double(total))) / Double(passes)
  }

  public func rates(at time: TimeInterval) -> (bytesPerSecond: Double?, secondsRemaining: Double?) {
    guard let first = samples.first, time - first.time >= 0.75 else { return (nil, nil) }
    // Count idle time even when a blocked network operation produces no callbacks.
    if time - (lastByteTime ?? first.time) >= 6 { return (0, nil) }
    let cutoff = time - 6
    let baseline = samples.last(where: { $0.time <= cutoff }) ?? first
    let elapsed = time - baseline.time
    guard elapsed > 0 else { return (nil, nil) }
    let speed = Double(bytes - baseline.bytes) / elapsed
    let remaining =
      Double(max(0, total - bytes)) + Double(passes - pass) * Double(max(bytes, total))
    return (speed, speed > 0 && remaining > 0 ? remaining / speed : nil)
  }
}
