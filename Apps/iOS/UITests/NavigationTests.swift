import XCTest

final class NavigationTests: XCTestCase {
  @MainActor func testOverviewInspection() {
    let app = XCUIApplication()
    app.launchArguments = ["--temporary-store", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    app.buttons["Explore sample readings"].tap()
    XCTAssertTrue(app.buttons["Exit sample mode"].waitForExistence(timeout: 5))
    let individual = app.switches["Show individual readings"].firstMatch
    XCTAssertTrue(individual.waitForExistence(timeout: 5))
    individual.tap()
    if individual.value as? String == "0" {
      individual.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }
    XCTAssertEqual(individual.value as? String, "1")
    let walk = app.segmentedControls.buttons["Walking"]
    XCTAssertTrue(walk.waitForExistence(timeout: 5))
    walk.tap()
    XCTAssertTrue(app.staticTexts["35 / 45 min"].exists)
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.name = "Walking"
    shot.lifetime = .keepAlways
    add(shot)
    let rhythm = app.buttons["rhythmSummary"]
    for _ in 0..<6 where !rhythm.isHittable { app.swipeUp() }
    rhythm.tap()
    XCTAssertTrue(app.navigationBars["AFIB indicators"].waitForExistence(timeout: 5))
  }

  @MainActor func testSampleSessionAndNavigation() {
    let app = XCUIApplication()
    app.launchArguments = ["--temporary-store", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    let explore = app.buttons["Explore sample readings"]
    XCTAssertTrue(explore.waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["Mac not paired"].exists)
    XCTAssertFalse(app.buttons["Pair with Mac"].exists)
    app.buttons["Set up measurements"].tap()
    app.buttons["Apple Health"].tap()
    XCTAssertTrue(app.staticTexts["No synced profile"].waitForExistence(timeout: 5))
    app.navigationBars.buttons.firstMatch.tap()
    app.buttons["connectionDetails"].tap()
    XCTAssertTrue(app.navigationBars["Pair with Mac"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Scan Mac QR code"].waitForExistence(timeout: 5))
    app.navigationBars.buttons.firstMatch.tap()
    app.tabBars.buttons["Overview"].tap()
    XCTAssertFalse(app.staticTexts["Stored readings"].exists)
    explore.tap()
    XCTAssertTrue(app.buttons["Exit sample mode"].waitForExistence(timeout: 5))
    func capture(_ name: String) {
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = name
      shot.lifetime = .keepAlways
      add(shot)
    }
    capture("Overview")
    let filters = app.segmentedControls.firstMatch
    XCTAssertTrue(filters.buttons.element(boundBy: 1).waitForExistence(timeout: 5))
    XCTAssertTrue(filters.buttons.element(boundBy: 1).isSelected)
    XCTAssertTrue(app.staticTexts["Blood Pressure"].exists)
    XCTAssertTrue(app.staticTexts["Heart Rate"].exists)
    for label in [0, 2, 3, 4, 1] {
      filters.buttons.element(boundBy: label).tap()
      XCTAssertTrue(filters.buttons.element(boundBy: label).isSelected)
    }
    let chart = app.descendants(matching: .any)["pressurePlot"].firstMatch
    XCTAssertTrue(chart.waitForExistence(timeout: 5))
    chart.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
    XCTAssertTrue(app.buttons["Clear selection"].firstMatch.waitForExistence(timeout: 5))
    app.buttons["Clear selection"].firstMatch.tap()
    app.tabBars.buttons["History"].tap()
    capture("History")
    app.buttons["historyFilters"].tap()
    app.buttons["Excluded"].tap()
    XCTAssertTrue(app.buttons["Clear filters"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons.matching(identifier: "historyReading").count, 1)
    app.buttons["Clear filters"].tap()
    app.buttons["historyReading"].firstMatch.tap()
    XCTAssertTrue(app.navigationBars["Reading"].waitForExistence(timeout: 5))
    capture("Detail")
    for tab in ["Settings", "Overview"] {
      app.tabBars.buttons[tab].tap()
      if tab == "Settings" {
        XCTAssertFalse(app.buttons["Pair with Mac"].exists)
        XCTAssertFalse(app.buttons["Apple Health"].exists)
      }
      XCTAssertTrue(app.navigationBars[tab].waitForExistence(timeout: 5))
    }
    app.buttons["Exit sample mode"].tap()
    XCTAssertTrue(explore.waitForExistence(timeout: 5))
  }
}
