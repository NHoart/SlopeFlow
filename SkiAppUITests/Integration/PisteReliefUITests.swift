import XCTest

@MainActor final class PisteReliefUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 12))
        element.tap()
    }

    private func open(_ fixture: String, dark: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", fixture, "-appearance", dark ? "dark" : "light"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        let piste = ["satellite": "Nord", "isolatedHeight": "Nord",
                     "staggeredProfile": "Versatz", "localCoverage": "Passage"][fixture] ?? "Süd"
        tap(app.buttons[piste])
        tap(app.buttons["openPisteRelief"])
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private var model: XCUIElement { app.descendants(matching: .any)["reliefModel"].firstMatch }

    func testSingleMissingHeightIsMarkedAndNotCounted() {
        open("isolatedHeight")
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        XCTAssertTrue(model.label.contains("geschätzt"))
        XCTAssertFalse(app.staticTexts["reliefCoverage"].label.contains("100 %"))
        XCTAssertTrue(app.staticTexts["reliefEstimates"].exists)
        capture("Einzelhöhe geschätzt")
    }

    func testLocalPassageDoesNotChangeComparisonCount() {
        open("localCoverage", dark: true)
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["reliefCoverage"].label.contains("100 %"))
        XCTAssertTrue(app.staticTexts["reliefSupplement"].exists)
        capture("Passage 3D")
        tap(app.buttons["reliefFlat"])
        XCTAssertTrue(app.staticTexts["geometrySupplement"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["geometryCount"].label, "1 Abfahrt")
        let toggle = app.switches["geometryTracks"].firstMatch
        toggle.coordinate(withNormalizedOffset: .init(dx: 0.91, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["geometryMap"].firstMatch.label.contains("eingeblendet"))
        capture("Passage mit Einzelspuren")
    }

    func testOffsetPartialRunsThroughReliefAndPlan() {
        open("staggeredProfile", dark: true)
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        let coverage = app.staticTexts["reliefCoverage"].label
        XCTAssertTrue(coverage.contains("Vorläufig") && coverage.contains("100 %"), coverage)
        capture("Versatz 3D")
        tap(app.buttons["reliefFlat"])
        let map = app.descendants(matching: .any)["geometryMap"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["geometryCount"].label, "2 Abfahrten")
        XCTAssertTrue(map.label.contains("Geschätzte Pistenfläche"))
        capture("Versatz 2D")
        let toggle = app.switches["geometryTracks"].firstMatch
        toggle.coordinate(withNormalizedOffset: .init(dx: 0.91, dy: 0.5)).tap()
        XCTAssertTrue(map.label.contains("eingeblendet"))
        capture("Versatz Einzelspuren")
    }

    func testSingleRecordedRunAfterRelaunchWithLargeText() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString]
        app.launchArguments = store + ["-skiTestReplay"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["liveRoute"])
        let completed = NSPredicate(format: "identifier == 'route' AND value CONTAINS '121 Punkte'")
        XCTAssertTrue(app.descendants(matching: .any).matching(completed).firstMatch.waitForExistence(timeout: 30))
        tap(app.buttons["liveStop"])
        app.keepWithoutPiste()
        XCTAssertTrue(app.staticTexts["summaryMaximum"].waitForExistence(timeout: 12))
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        tap(app.buttons["createPiste"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText("Tal")
        tap(app.buttons["savePiste"])
        XCTAssertTrue(field.waitForNonExistence(timeout: 12))
        app.terminate()

        app.launchArguments = store + ["-appearance", "dark", "-UIPreferredContentSizeCategoryName",
                                       "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Tal"])
        tap(app.buttons["openPisteRelief"])
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        XCTAssertTrue(model.label.contains("Start 1800 m"), model.label)
        XCTAssertTrue(app.staticTexts["reliefCoverage"].label.contains("Eine vergleichbare Abfahrt"))
        capture("Einzelne gespeicherte Abfahrt mit großer Schrift")
    }

    func testSouthBendsGapAndGestures() {
        open("relief")
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        XCTAssertTrue(model.label.contains("1960 m"), model.label)
        XCTAssertTrue(model.label.contains("1800 m"))
        let home = model.value as? String
        let coverage = app.staticTexts["reliefCoverage"].label
        XCTAssertTrue(coverage.contains("2 von 2"), coverage)
        XCTAssertFalse(coverage.contains("100 %"))
        XCTAssertFalse(app.maps.firstMatch.exists)
        capture("Süd mit Höhenlücke")
        let center = model.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        let right = model.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: 0.4))
        center.press(forDuration: 0.1, thenDragTo: right)
        let rotated = model.value as? String
        XCTAssertNotEqual(home, rotated)
        capture("Gedreht")
        model.pinch(withScale: 1.6, velocity: 2)
        let zoomed = model.value as? String
        XCTAssertNotEqual(rotated, zoomed)
        tap(app.segmentedControls["reliefDrag"].buttons["Schieben"])
        center.press(forDuration: 0.1, thenDragTo: right)
        XCTAssertNotEqual(zoomed, model.value as? String)
        tap(app.buttons["reliefReset"])
        XCTAssertEqual(model.value as? String, home)
        tap(app.segmentedControls["reliefScale"].buttons["×4"])
        XCTAssertTrue((model.value as? String)?.contains("×4") == true)
        capture("Vierfache Höhe")
        tap(app.buttons["reliefReset"])
        XCTAssertEqual(model.value as? String, home)
    }

    func testNorthInDarkModeAndOfflineReturn() {
        open("satellite", dark: true)
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        XCTAssertTrue(model.label.contains("1800 m"))
        XCTAssertTrue(model.label.contains("1720 m"))
        XCTAssertTrue(app.staticTexts["reliefCoverage"].label.contains("100 %"))
        capture("Nord dunkel")
        tap(app.buttons["reliefFlat"])
        XCTAssertTrue(app.segmentedControls["routeMode"].buttons["Offline"].isSelected)
        XCTAssertTrue(app.switches["geometryTracks"].firstMatch.exists)
        capture("Nord dunkel mit Markierung")
    }

    func testLegacyAndInaccurateHeightsFallBackTo2D() {
        open("reliefMissing")
        XCTAssertTrue(app.staticTexts["reliefUnavailable"].waitForExistence(timeout: 10))
        XCTAssertFalse(model.exists)
        XCTAssertTrue(app.staticTexts["reliefCoverage"].label.contains("0 von 2"))
        capture("Fehlende Höhen")
        tap(app.buttons["reliefFlat"])
        XCTAssertTrue(app.descendants(matching: .any)["geometryMap"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.maps.firstMatch.exists)
    }
}
