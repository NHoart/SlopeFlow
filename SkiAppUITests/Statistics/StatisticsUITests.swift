import XCTest

@MainActor final class StatisticsUITests: XCTestCase {
    let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        element.tap()
    }

    private func check(_ key: String, _ value: String) {
        let element = app.descendants(matching: .any)[key].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        XCTAssertTrue(element.label.contains(value), element.label)
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDayAllAndPreviousDate() {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "statistics", "-appearance", "light"]
        app.launch()
        tap(app.tabBars.buttons["Statistik"])
        check("statsCount", "2")
        check("statsPartial", "1 teilweise")
        check("statsDistance", "1,30 km")
        check("statsHeight", "110 m")
        check("statsTime", "00:01:50")
        check("statsAverage", "42,5 km/h")
        check("statsPeak", "54,0 km/h")
        check("statsTurns", "–")
        capture("Tag")
        app.swipeUp()
        tap(app.buttons["Fahrzeit"])
        check("statsBar", "00:00:50")
        capture("Bewegungszeit")
        app.swipeDown()
        tap(app.buttons["Älterer Tag"])
        check("statsDistance", "0,48 km")
        tap(app.buttons["Neuerer Tag"])
        check("statsDistance", "1,30 km")
        tap(app.buttons["Alle Fahrten"])
        check("statsCount", "3")
        check("statsDistance", "1,78 km")
        check("statsTime", "00:02:50")
        capture("Alle Fahrten")
    }

    func testUnassignedReplaySurvivesRelaunch() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestDropout"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["liveRoute"])
        let route = NSPredicate(format: "identifier == 'route' AND value CONTAINS '101 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(route).firstMatch.waitForExistence(timeout: 20))
        tap(app.buttons["liveStop"])
        app.keepWithoutPiste()
        tap(app.tabBars.buttons["Statistik"])
        check("statsPartial", "1 teilweise")
        check("statsCount", "1")
        let time = app.descendants(matching: .any)["statsTime"].firstMatch.label
        XCTAssertTrue(time.contains("00:00:"))
        app.terminate()
        app.launchArguments = store
        app.launch()
        tap(app.tabBars.buttons["Statistik"])
        check("statsCount", "1")
        check("statsTime", time)
        check("statsPartial", "1 teilweise")
    }

    func testDarkHistoryAndPartialPiste() {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "statistics", "-appearance", "dark"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["day"].firstMatch)
        check("statsPartial", "1 teilweise")
        check("statsAverage", "42,5 km/h")
        capture("Tagesübersicht dunkel")
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Blau"])
        let profile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch
        tap(profile)
        XCTAssertTrue(profile.label.contains("1 Aufnahme berücksichtigt"), profile.label)
        check("profileCoverage", "1 teilweise")
        capture("Profil mit GPS-Lücke")
    }
}
