import XCTest

@MainActor final class SatelliteUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 10), element.description)
        element.tap()
    }

    private func launch(dark: Bool = false, large: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["-skiFixture", "satellite", "-appearance", dark ? "dark" : "light",
                               "-UIPreferredContentSizeCategoryName", large ? "UICTContentSizeCategoryAccessibilityL" : "UICTContentSizeCategoryL"]
        app.launch()
        tap(app.tabBars.buttons["Meine Fahrten"])
    }

    private func openPiste() {
        tap(app.buttons["pisteHistory"])
        tap(app.buttons["Nord"])
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    // Start on list content outside the interactive map and the back-swipe edge.
    private func scrollList(_ delta: CGFloat, from y: CGFloat = 0.68) {
        let start = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: y))
        let end = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: y - delta))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    private func showSatellite(_ offline: String, editor: Bool = false) {
        let control = app.segmentedControls["routeMode"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 8))
        XCTAssertTrue(control.buttons["Offline"].isSelected)
        XCTAssertTrue(element(offline).exists)
        // The reference map stays selected beneath the editor sheet and can
        // still be listed in XCTest's application-wide accessibility hierarchy.
        if !editor { XCTAssertFalse(app.buttons["fitRoute"].exists) }
        tap(control.buttons["Satellit"])
        XCTAssertTrue(app.buttons["fitRoute"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(control.buttons["Satellit"].isSelected)
        if editor { XCTAssertFalse(element(offline).exists) }
    }

    private func backToOffline(_ id: String) {
        tap(app.segmentedControls["routeMode"].firstMatch.buttons["Offline"])
        XCTAssertTrue(element(id).waitForExistence(timeout: 8))
        XCTAssertTrue(app.segmentedControls["routeMode"].firstMatch.buttons["Offline"].isSelected)
        if id != "markerMap" { XCTAssertFalse(app.buttons["fitRoute"].exists) }
    }

    func testSessionGapStopAndOfflineSelection() {
        launch()
        // The newest fixture is unassigned. Grouping by piste puts Nord first.
        tap(app.buttons["historyOrder"])
        tap(app.buttons["Chronologisch"])
        tap(app.buttons["session"].firstMatch)
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 10))
        scrollList(0.38)
        showSatellite("route")
        XCTAssertTrue(app.staticTexts["Satellit benötigt Internet · Apple Karten"].exists)
        let stop = app.buttons["descentStop1"]
        XCTAssertEqual(stop.label, "Stopp 1, 3 Sekunden, Messpunkt 21")
        if !stop.isHittable { scrollList(0.12) }
        tap(stop)
        XCTAssertEqual(element("speedReading").label, "Punkt 21 von 66 · 0,0 km/h")
        capture("Satellit – Stopp und GPS-Lücke")
        backToOffline("route")
        XCTAssertEqual(element("speedReading").label, "Punkt 21 von 66 · 0,0 km/h")
        capture("Offline – gleicher Messpunkt")
    }

    func testOfflineSurfaceKeepsMarkersAndComparisonUsesIndividualRoutes() {
        launch(dark: true)
        openPiste()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch)
        tap(app.buttons["openPisteGeometry"])
        let map = element("geometryMap")
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        XCTAssertTrue(map.label.contains("Geschätzte Pistenfläche"))
        XCTAssertTrue(app.segmentedControls["routeMode"].buttons["Offline"].isSelected)
        XCTAssertEqual(app.switches["geometryTracks"].firstMatch.value as? String, "0")
        XCTAssertFalse(app.maps.firstMatch.exists)
        capture("Nord offline mit Aussicht")
        tap(app.buttons["openPisteMarkers"])
        XCTAssertTrue(app.buttons["editMarker"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["editMarker"].firstMatch.label.contains("Felsen"))
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.buttons["compareRides"])
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(element("route").waitForExistence(timeout: 8))
        XCTAssertTrue(element("speedReading").waitForExistence(timeout: 8))
        XCTAssertTrue(element("speedReading").label.contains("28,8 km/h"))
        XCTAssertFalse(map.exists)
        XCTAssertFalse(app.switches["geometryTracks"].firstMatch.exists)
        capture("Vergleich mit Einzelspur")
    }

    func testProfileCorridorAndMarker() {
        launch(dark: true)
        openPiste()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pistenprofil'")).firstMatch)
        tap(app.buttons["openPisteGeometry"])
        showSatellite("geometryMap")
        let toggle = app.switches["geometryTracks"].firstMatch
        XCTAssertTrue(toggle.exists)
        // Drag on the margin, outside both the mode picker and MapKit.
        let margin = app.coordinate(withNormalizedOffset: .init(dx: 0.96, dy: 0.55))
        margin.press(forDuration: 0.1, thenDragTo: margin.withOffset(.init(dx: 0, dy: -145)),
                     withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.segmentedControls["routeMode"].buttons["Satellit"].isSelected)
        let map = element("satelliteMap")
        let corridor = map.waitForExistence(timeout: 4) ? map : app.maps.firstMatch
        XCTAssertTrue(corridor.waitForExistence(timeout: 5))
        corridor.pinch(withScale: 2, velocity: 2)
        corridor.rotate(.pi / 4, withVelocity: 1)
        let previous = toggle.value as? String
        capture("Satellit – Fläche und Aussicht")
        // The accessibility frame includes the label. Tap the switch at the trailing edge.
        toggle.coordinate(withNormalizedOffset: .init(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(previous, "0")
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        wait(for: [on], timeout: 5)
        capture("Satellit – Fläche mit Einzelspuren")
        tap(app.buttons["fitRoute"])
        backToOffline("geometryMap")
    }

    func testReferenceSelectionAndEditor() {
        launch(dark: true)
        openPiste()
        tap(app.buttons["openPisteMarkers"])
        XCTAssertTrue(element("markerMap").waitForExistence(timeout: 10))
        if !app.buttons["editMarker"].exists { scrollList(0.12) }
        XCTAssertTrue(app.buttons["editMarker"].exists)
        XCTAssertTrue(app.buttons["editMarker"].label.contains("Felsen"))
        showSatellite("markerMap")
        capture("Satellit – Referenz mit Markierung")
        // Some SDK versions expose the native map through its MapKit element.
        let map = element("satelliteMap")
        let reference = map.exists ? map : app.maps.firstMatch
        XCTAssertTrue(reference.exists)
        reference.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let reading = app.staticTexts["markerPointReading"]
        XCTAssertTrue(reading.waitForExistence(timeout: 8))
        XCTAssertEqual(reading.label, "Messpunkt 41 von 81")
        showSatellite("markerMap", editor: true)
        app.sliders["markerPoint"].adjust(toNormalizedSliderPosition: 0.75)
        XCTAssertNotEqual(reading.label, "Messpunkt 41 von 81")
        let changed = reading.label
        capture("Satellit – verschobene Markierung")
        backToOffline("markerMap")
        XCTAssertEqual(reading.label, changed)
    }

    func testComparisonModesAreIndependent() {
        launch()
        openPiste()
        tap(app.buttons["compareRides"])
        app.swipeUp(velocity: .slow)
        showSatellite("route")
        capture("Vergleich – Satellit A")
        let fit = app.buttons["fitRoute"].firstMatch
        if fit.frame.maxY > app.tabBars.firstMatch.frame.minY {
            scrollList(0.16, from: 0.31)
        }
        fit.swipeUp(velocity: .slow)
        if !element("route").isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element("route").isHittable)
        let offline = app.segmentedControls.matching(identifier: "routeMode").allElementsBoundByIndex
        XCTAssertTrue(offline.contains { $0.buttons["Offline"].isSelected })
        capture("Vergleich – Offline B")
    }
}
