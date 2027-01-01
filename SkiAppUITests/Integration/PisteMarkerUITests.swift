import XCTest

@MainActor final class PisteMarkerUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 12))
        element.tap()
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openPiste() {
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Nord"])
    }

    func testMarkEditReopenAndDeleteFromHistory() {
        continueAfterFailure = false
        let store = ["-skiTestStore", UUID().uuidString, "-skiTestReplay"]
        app.launchArguments = store + ["-appearance", "light"]
        app.launch()
        tap(app.buttons["start"])
        tap(app.buttons["liveRoute"])
        // A loaded simulator can still be consuming the replay when Stop first appears.
        let fullRoute = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'route' AND value CONTAINS '121 Punkte'")).firstMatch
        XCTAssertTrue(fullRoute.waitForExistence(timeout: 45))
        tap(app.buttons["liveStop"])
        app.keepWithoutPiste()
        XCTAssertTrue(app.staticTexts["summaryMaximum"].waitForExistence(timeout: 12))
        tap(app.tabBars.buttons["Meine Fahrten"])
        tap(app.buttons["session"].firstMatch)
        tap(app.buttons["createPiste"])
        let field = app.textFields["pisteName"]
        tap(field)
        field.typeText("Nord")
        tap(app.buttons["savePiste"])
        tap(app.buttons["openPisteHistory"])
        tap(app.buttons["openPisteMarkers"])
        XCTAssertTrue(app.staticTexts["noMarkers"].waitForExistence(timeout: 8))
        let map = app.descendants(matching: .any)["markerMap"].firstMatch
        XCTAssertTrue(map.label.contains("Norden oben"))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let save = app.buttons["saveMarker"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertFalse(save.isEnabled)
        let slider = app.sliders["markerPoint"]
        let reading = app.staticTexts["markerPointReading"]
        let selected = reading.label
        XCTAssertEqual(selected, "Messpunkt 41 von 121")
        XCTAssertTrue(slider.label.contains("GPS-Spur"))
        tap(app.buttons["markerCategory"])
        tap(app.buttons["Aussicht"])
        let name = app.textFields["markerName"]
        tap(name)
        name.typeText("Felsen")
        let note = app.descendants(matching: .any)["markerNote"].firstMatch
        tap(note)
        note.typeText("Blick ins Tal")
        tap(save)
        let row = app.buttons["editMarker"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("Blick ins Tal"))
        capture("Gespeicherte Aussicht hell")
        app.terminate()

        app.launchArguments = store + ["-appearance", "dark"]
        app.launch()
        openPiste()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch)
        tap(app.buttons["openPisteGeometry"])
        XCTAssertTrue(app.descendants(matching: .any)["geometryMap"].firstMatch.waitForExistence(timeout: 8))
        capture("Draufsicht mit Markierung dunkel")
        tap(app.buttons["openPisteMarkers"])
        tap(row)
        XCTAssertEqual(reading.label, selected)
        // Move well beyond the thumb at point 41 (one third of the track).
        slider.adjust(toNormalizedSliderPosition: 0.75)
        XCTAssertNotEqual(reading.label, selected)
        tap(name)
        name.typeText(" West")
        tap(save)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("Felsen West"))
        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["start"])
        XCTAssertTrue(app.buttons["stop"].waitForExistence(timeout: 15))
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertFalse(app.buttons["addMarker"].exists)
        XCTAssertFalse(row.exists)
        tap(app.tabBars.buttons["Aufnahme"])
        tap(app.buttons["stop"])
        // This mixed descent/lift replay leaves the second piste choice open.
        app.keepWithoutPiste()
        XCTAssertTrue(app.staticTexts["summaryMaximum"].waitForExistence(timeout: 12))
        app.terminate()

        app.launchArguments = store + [
            "-appearance", "dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
        ]
        app.launch()
        openPiste()
        tap(app.buttons["openPisteMarkers"])
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        capture("Markierungen dunkel groß")
        app.swipeUp()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertEqual(row.label, "Felsen West, Aussicht, Blick ins Tal")
        tap(row)
        app.swipeUp()
        tap(app.buttons["deleteMarker"])
        tap(app.alerts.buttons["Abbrechen"])
        tap(app.buttons["deleteMarker"])
        tap(app.alerts.buttons["Löschen"])
        XCTAssertTrue(app.staticTexts["noMarkers"].waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = store
        app.launch()
        openPiste()
        tap(app.buttons["openPisteMarkers"])
        XCTAssertTrue(app.staticTexts["noMarkers"].waitForExistence(timeout: 8))
        tap(app.tabBars.buttons["Einstellungen"])
        tap(app.buttons["deleteAll"])
        tap(app.alerts.buttons["Alle löschen"])
        tap(app.tabBars.buttons["Meine Fahrten"])
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        tap(app.buttons["addMarker"])
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(reading.label, "Messpunkt 1 von 121")
        tap(name)
        name.typeText("Start")
        tap(save)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertEqual(row.label, "Start, Pistenstelle")
        capture("Markierung ohne verbleibende Fahrt")
    }
}
