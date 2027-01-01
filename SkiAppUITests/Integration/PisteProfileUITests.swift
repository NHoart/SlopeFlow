import XCTest

@MainActor final class PisteProfileUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    private func recordFullReplay() {
        tap(app.buttons["start"])
        // The countdown ends before all queued replay fixes reach the recorder.
        let live = app.buttons["liveRoute"]
        XCTAssertTrue(live.waitForExistence(timeout: 15))
        live.tap()
        let complete = NSPredicate(format: "identifier == 'route' AND value CONTAINS '121 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(complete).firstMatch.waitForExistence(timeout: 15))
        tap(app.buttons["liveStop"])
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func read(_ id: String, _ fragments: String...) {
        let metric = app.descendants(matching: .any)[id].firstMatch
        for _ in 0..<6 {
            if metric.exists && metric.isHittable && metric.frame.maxY < app.tabBars.firstMatch.frame.minY { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(metric.isHittable)
        for fragment in fragments { XCTAssertTrue(metric.label.contains(fragment), metric.label) }
    }

    func testShortProfileCountsSeparateDescentsInSavedRecordings() {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "shortProfile", "-appearance", "light"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Kurz"])
        let profile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch
        tap(profile)
        XCTAssertTrue(profile.label.contains("10 Abfahrten · 9 von 9 Aufnahmen"), profile.label)
        read("profileCoverage", "10 teilweise gemessen", "Zeitabdeckung")
        read("profileTime", "Teilwert", "10 Abfahrten")
        read("profileDistance", "Teilwert", "10 Abfahrten")
        capture("Einzelabfahrten aus neun Aufnahmen")
        read("profileDescent", "– Hm")
        read("profileTurns", "– Kurven")
        read("profilePartialTurns", "Teilwerte aus 8 Abfahrten", "31 Kurven erkannt", "nicht zum Median")
        app.swipeDown()
        app.swipeDown()
        tap(app.buttons["openPisteGeometry"])
        let count = app.staticTexts["geometryCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 8))
        XCTAssertEqual(count.label, "10 Abfahrten")
        let map = app.descendants(matching: .any)["geometryMap"].firstMatch
        XCTAssertTrue(map.label.contains("Geschätzte Pistenfläche"))
        capture("Kurz aus zehn Abfahrten")
        let tracks = app.switches["geometryTracks"].firstMatch
        tracks.coordinate(withNormalizedOffset: .init(dx: 0.91, dy: 0.5)).tap()
        XCTAssertTrue(map.label.contains("eingeblendet"))
        capture("Kurz mit Spuren")
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons["openPisteRelief"])
        let relief = app.descendants(matching: .any)["reliefModel"].firstMatch
        XCTAssertTrue(relief.waitForExistence(timeout: 10))
        capture("Kurz in 3D")
        let home = relief.value as? String
        tap(app.buttons["Vergrößern"])
        tap(app.buttons["Vergrößern"])
        XCTAssertNotEqual(relief.value as? String, home)
        capture("Kurz mit Zoom")
        let zoomed = relief.value as? String
        let center = relief.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let right = relief.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: 0.5))
        center.press(forDuration: 0.1, thenDragTo: right)
        XCTAssertNotEqual(relief.value as? String, zoomed)
        capture("Kurz gedreht mit Zoom")
        tap(app.buttons["reliefReset"])
        XCTAssertEqual(relief.value as? String, home)
    }

    func testSixPartialRidesFromHistoryWithOpenGapsInBothViews() {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "partialProfile"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["West"])
        let profile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch
        tap(profile)
        XCTAssertTrue(profile.label.contains("6 von 6"), profile.label)
        XCTAssertTrue(profile.label.contains("Teilweise"), profile.label)
        read("profileCoverage", "90–96 %", "Zeitabdeckung")
        read("profileTime", "Teilwert", "0:58", "6 Abfahrten")
        read("profileDistance", "Teilwert", "464 m")
        capture("Teilwerte von sechs Abfahrten")
        read("profileDescent", "– Hm")
        read("profileSpeed", "28,8 km/h")
        read("profileTurns", "– Kurven")
        app.swipeDown()
        app.swipeDown()
        tap(app.buttons["openPisteRelief"])
        XCTAssertTrue(app.descendants(matching: .any)["reliefModel"].firstMatch.waitForExistence(timeout: 10))
        let coverage = app.staticTexts["reliefCoverage"].label
        XCTAssertTrue(coverage.contains("Vorläufig") && !coverage.contains("100 %"), coverage)
        capture("Teilweises Relief")
        tap(app.buttons["reliefFlat"])
        XCTAssertTrue(app.descendants(matching: .any)["geometryMap"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["geometryStatus"].label.contains("Teilspuren"))
        XCTAssertEqual(app.switches["geometryTracks"].firstMatch.value as? String, "0")
        capture("Draufsicht der Teilspuren")
    }

    func testProfileFromHistoryAndRepeatedReplayAtLargeSize() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestReplay"]
        app.launch()
        recordFullReplay()
        app.keepWithoutPiste()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        tap(app.buttons["createPiste"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText("Nord")
        tap(app.buttons["savePiste"])
        tap(app.buttons["openPisteHistory"])
        let profile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch
        tap(profile)
        XCTAssertTrue(profile.label.contains("Vorläufig"), profile.label)
        read("profileTime", "Fahrzeit", "min:s", "1 Abfahrt")
        read("profileDistance", "Strecke", "m")
        read("profileDescent", "Höhenverlust", "Hm")
        read("profileSpeed", "28,8 km/h")
        read("profileTurns", "0 Kurven")
        capture("Profil einer Abfahrt")

        app.terminate()
        app.launch()
        tap(app.buttons["pisteMenu"])
        tap(app.buttons["Nord"])
        recordFullReplay()
        app.terminate()

        app.launchArguments = store + [
            "-appearance", "dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
        ]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Nord"])
        tap(profile)
        XCTAssertTrue(profile.label.contains("2 von 2"), profile.label)
        read("profileTime", "2 Abfahrten")
        capture("Große Schrift · Zeit")
        read("profileDistance", "2 Abfahrten")
        read("profileDescent", "2 Abfahrten")
        read("profileSpeed", "28,8 km/h")
        read("profileTurns", "0 Kurven", "2 Abfahrten")
        capture("Große Schrift · Kurven")
        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 15))
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertFalse(profile.exists)
        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["stop"])
    }
}
