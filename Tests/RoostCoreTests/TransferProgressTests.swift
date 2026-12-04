import XCTest

@testable import RoostCore

final class TransferProgressTests: XCTestCase {
  func testArchiveIncludesReadbackAndResetsSpeedForVerification() throws {
    var meter = TransferMeter()
    meter.record(.begin("Archivieren", bytes: 100, pass: 1, passes: 2), at: 0)
    XCTAssertNil(meter.rates(at: 0.1).secondsRemaining)
    meter.record(.advance("Archivieren", 40), at: 2)
    XCTAssertEqual(meter.fraction, 0.2)
    XCTAssertEqual(meter.rates(at: 2).bytesPerSecond, 20)
    XCTAssertEqual(meter.rates(at: 2).secondsRemaining, 8)
    meter.record(.begin("Prüfen", bytes: 120, pass: 2, passes: 2), at: 8)
    XCTAssertEqual(meter.fraction, 0.5)
    XCTAssertNil(meter.rates(at: 8).bytesPerSecond)
    meter.record(.advance("Prüfen", 60), at: 10)
    XCTAssertEqual(meter.fraction, 0.75)
    XCTAssertEqual(meter.rates(at: 10).secondsRemaining, 2)
    meter.record(.status("Abschließen"), at: 11)
    XCTAssertNil(meter.fraction)
    XCTAssertNil(meter.rates(at: 11).secondsRemaining)
  }

  func testNoETADuringStallAndRecoveryUsesRecentRate() {
    var meter = TransferMeter()
    meter.record(.begin("Wiederherstellen", bytes: 100, pass: 1, passes: 1), at: 0)
    meter.record(.advance("Wiederherstellen", 20), at: 1)
    XCTAssertEqual(meter.rates(at: 8).bytesPerSecond, 0)
    XCTAssertNil(meter.rates(at: 8).secondsRemaining)
    for t in 9...16 { meter.record(.advance("Wiederherstellen", 5), at: Double(t)) }
    XCTAssertEqual(meter.rates(at: 16).bytesPerSecond, 5)
    XCTAssertEqual(meter.rates(at: 16).secondsRemaining, 8)
  }
}
