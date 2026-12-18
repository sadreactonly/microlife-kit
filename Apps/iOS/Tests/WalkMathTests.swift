import Foundation
import XCTest

final class WalkMathTests: XCTestCase {
  private func time(_ seconds: TimeInterval) -> Date {
    Date(timeIntervalSince1970: seconds)
  }

  private func interval(_ start: TimeInterval, _ end: TimeInterval) -> DateInterval {
    DateInterval(start: time(start), end: time(end))
  }

  func testPausesAndClipping() {
    let actual = WalkMath.active(
      start: time(0), end: time(100),
      pauses: [interval(20, 35), interval(30, 45), interval(80, 120)],
      duration: 55, window: interval(10, 90))
    XCTAssertEqual(actual, [interval(10, 20), interval(45, 80)])
  }

  func testDurationCapAppliesBeforeClippingAcrossDays() {
    let actual = WalkMath.active(
      start: time(0), end: time(100), pauses: [interval(10, 30)],
      duration: 25, window: interval(20, 100))
    XCTAssertEqual(actual, [interval(30, 45)])
    XCTAssertTrue(
      WalkMath.active(
        start: time(0), end: time(100), pauses: [], duration: 10,
        window: interval(20, 100)
      ).isEmpty)
  }

  func testInvalidDurationAndEmptyWorkout() {
    XCTAssertTrue(
      WalkMath.active(
        start: time(0), end: time(100), pauses: [], duration: .nan,
        window: interval(0, 100)
      ).isEmpty)
    XCTAssertTrue(
      WalkMath.active(
        start: time(10), end: time(10), pauses: [], duration: 5,
        window: interval(0, 100)
      ).isEmpty)
  }

  func testMergePreventsDoubleCounting() {
    XCTAssertEqual(
      WalkMath.merged([
        interval(20, 40), interval(0, 25), interval(40, 50), interval(60, 70),
        interval(10, 10),
      ]),
      [interval(0, 50), interval(60, 70)])
  }

  func testGoalAndWalkingHeartRateExcludeGapsAndOtherWorkouts() {
    let workouts = [
      Training(
        id: UUID(), name: "Walk", start: time(0), walking: true,
        active: [interval(0, 900), interval(1000, 2000)]),
      Training(
        id: UUID(), name: "Walk", start: time(1800), walking: true, active: [interval(1800, 2800)]),
      Training(
        id: UUID(), name: "Run", start: time(3000), walking: false, active: [interval(3000, 4000)]),
    ]
    let samples = [0, 900, 950, 1000, 1850, 2800, 3300].map {
      WatchBeat(id: UUID(), time: time(Double($0)), bpm: 85)
    }
    let data = WatchActivity(steps: 8000, meters: 5000, beats: samples, workouts: workouts)
    XCTAssertEqual(data.walkingSeconds, 45 * 60)
    XCTAssertEqual(data.samples(during: data.walks).map(\.time), [time(0), time(1000), time(1850)])
  }

  func testWatchIdentification() {
    XCTAssertTrue(WalkMath.isWatch(product: "Watch6,2", model: nil, manufacturer: "Apple Inc."))
    XCTAssertTrue(
      WalkMath.isWatch(product: nil, model: "Apple Watch Ultra 2", manufacturer: "Apple"))
    XCTAssertTrue(WalkMath.isWatch(product: "Watch9,1", model: nil, manufacturer: nil))
    XCTAssertFalse(WalkMath.isWatch(product: "iPhone17,1", model: "iPhone", manufacturer: "Apple"))
    XCTAssertFalse(WalkMath.isWatch(product: nil, model: "Apple Watch", manufacturer: "Other"))
    XCTAssertFalse(WalkMath.isWatch(product: "Watch", model: nil, manufacturer: nil))
    XCTAssertFalse(WalkMath.isWatch(product: nil, model: nil, manufacturer: nil))
  }
}
