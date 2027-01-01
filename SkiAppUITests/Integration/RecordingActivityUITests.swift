// Opt in on a dedicated iPhone 13 Pro simulator with Live Activities enabled.
// Notification Center exposes the same WidgetKit card without a passcode.
#if targetEnvironment(simulator) && SKI_ACTIVITY_CHECK
    import XCTest

    @MainActor final class RecordingActivityUITests: XCTestCase {
        private let app = XCUIApplication()
        private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        private func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }

        // Opt in during the local ski window on iOS 26+.
        #if SKI_DAY_GPS
            // Pre-authorize location and feed fresh locations from the first
            // "Bereit 1" attachment until the second stop.
            func testSkiDayCoreLocation() { exerciseSkiDay(gps: true) }
        #endif

        #if SKI_DAY_CHECK
            func testSkiDayFromSettingsThroughTwoRuns() { exerciseSkiDay(gps: false) }
        #endif

        #if SKI_DAY_BOUNDARY_CHECK
            // Start the test between 15:55 and 15:59 local time.
            func testRealWindowEnd() throws {
                let end = try XCTUnwrap(Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: .now))
                try XCTSkipUnless((60...300).contains(end.timeIntervalSinceNow))
                exerciseSkiDay(gps: false, end: end)
            }
        #endif

        private func exerciseSkiDay(gps: Bool, end: Date? = nil) {
            continueAfterFailure = false
            let store = ["-skiTestStore", UUID().uuidString]
            app.launchArguments = store + [gps ? "-skiTestGPS" : "-skiTestMovingReplay"]
            app.launch()
            let settings = app.tabBars.buttons["Einstellungen"]
            XCTAssertTrue(settings.waitForExistence(timeout: 12))
            settings.tap()
            let toggle = app.switches["skiDay"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 8))
            toggle.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)).tap()
            let status = app.staticTexts["skiDayStatus"]
            XCTAssertTrue(status.waitForExistence(timeout: 8))
            capture("Skitag – Einstellungen")
            XCTAssertTrue(status.label.contains("Bereit"), status.label)
            XCTAssertTrue(status.label.contains("Geplant"), status.label)

            XCUIDevice.shared.press(.home)
            let top = system.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0))
            top.press(forDuration: 0.1, thenDragTo: system.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.9)))
            let allow = system.buttons.matching(NSPredicate(format: "label IN %@", ["Erlauben", "Allow", "Immer erlauben", "Always Allow"])).firstMatch
            if allow.waitForExistence(timeout: 3) { allow.tap() }
            let button = system.buttons["recordingActivityButton"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            if allow.exists { allow.tap() }
            if let end {
                XCTAssertEqual(button.label, "Abfahrt starten")
                capture("Vor 16 Uhr")
                sleep(UInt32(max(0, end.timeIntervalSinceNow + 5)))
                capture("Nach 16 Uhr")
                if button.exists { button.tap() } // Stale render must still fail closed.
                XCTAssertTrue(button.waitForNonExistence(timeout: 12))
                XCUIDevice.shared.press(.home)
                app.activate()
                XCTAssertTrue(status.waitForExistence(timeout: 10))
                XCTAssertFalse(status.label.contains("Bereit"))
                XCTAssertTrue(status.label.contains("Geplant"))
                toggle.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)).tap()
                app.tabBars.buttons["Aufnahme"].tap()
                XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 8))
                app.tabBars.buttons["Meine Fahrten"].tap()
                XCTAssertEqual(app.buttons.matching(identifier: "session").count, 0)
                return
            }
            for index in 1...2 {
                XCTAssertTrue(button.wait(for: \.label, toEqual: "Abfahrt starten", timeout: 10))
                XCTAssertEqual(system.buttons.matching(identifier: "recordingActivityButton").count, 1)
                capture("Bereit \(index)")
                button.tap()
                XCTAssertTrue(button.wait(for: \.label, toEqual: "Start abbrechen", timeout: 6))
                capture("Countdown \(index)")
                XCTAssertTrue(button.wait(for: \.label, toEqual: "Aufnahme stoppen", timeout: 12))
                if gps {
                    XCTAssertTrue(system.staticTexts["Aufnahme läuft"].waitForExistence(timeout: 10))
                    sleep(5)
                } else {
                    XCTAssertTrue(system.staticTexts["Fahrzeit 00:00:40"].waitForExistence(timeout: 10))
                }
                XCTAssertNotEqual(app.state, .runningForeground)
                capture("Aufnahme \(index)")
                button.tap()
            }
            XCTAssertTrue(button.wait(for: \.label, toEqual: "Abfahrt starten", timeout: 12))
            XCUIDevice.shared.press(.home)
            app.terminate()
            app.launch()
            if gps {
                for _ in 0..<2 where app.buttons["noPisteChoice"].waitForExistence(timeout: 2) {
                    app.buttons["noPisteChoice"].tap()
                    sleep(1)
                }
            } else {
                let choice = app.buttons["noPisteChoice"]
                XCTAssertTrue(choice.waitForExistence(timeout: 10))
                choice.tap()
                sleep(1)
                app.keepWithoutPiste()
            }
            settings.tap()
            XCTAssertTrue(status.waitForExistence(timeout: 10))
            XCTAssertTrue(status.label.contains("Bereit"), status.label)
            XCTAssertTrue(status.label.contains("Geplant"), status.label)
            toggle.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)).tap()
            XCTAssertTrue(status.waitForNonExistence(timeout: 5))
            app.tabBars.buttons["Meine Fahrten"].tap()
            XCTAssertEqual(app.buttons.matching(identifier: "session").count, 2)
        }

        func testStopFromSystemAndReopen() {
            continueAfterFailure = false
            let store = ["-skiTestStore", UUID().uuidString]
            app.launchArguments = store + ["-skiTestMovingReplay"]
            app.launch()
            XCTAssertTrue(app.buttons["start"].waitForExistence(timeout: 12))
            app.buttons["start"].tap()
            XCTAssertTrue(app.staticTexts["liveRideTime"].wait(for: \.label, toEqual: "00:00:40", timeout: 15))
            sleep(6)
            XCUIDevice.shared.press(.home)
            capture("Home")
            let top = system.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0))
            top.press(forDuration: 0.1, thenDragTo: system.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.9)))
            let allow = system.buttons.matching(NSPredicate(format: "label IN %@", ["Erlauben", "Allow", "Immer erlauben", "Always Allow"])).firstMatch
            if allow.waitForExistence(timeout: 3) { allow.tap() }
            let button = system.buttons["recordingActivityButton"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            XCTAssertEqual(button.label, "Aufnahme stoppen")
            XCTAssertTrue(system.staticTexts["Fahrzeit 00:00:40"].waitForExistence(timeout: 8))
            capture("Live-Aktivität")
            button.tap()
            XCTAssertTrue(button.waitForNonExistence(timeout: 12))
            XCTAssertTrue(system.staticTexts["SlopeFlow"].firstMatch.waitForNonExistence(timeout: 8))
            capture("Nach Stopp")
            XCTAssertTrue(system.otherElements["lockscreen-date-view"].firstMatch.exists)
            XCUIDevice.shared.press(.home)
            app.terminate()
            app.launchArguments = store
            app.launch()
            app.keepWithoutPiste()
            XCTAssertTrue(app.staticTexts["summaryRideTime"].waitForExistence(timeout: 8))
            XCTAssertEqual(app.staticTexts["summaryRideTime"].label, "00:00:40")
            app.tabBars.buttons["Meine Fahrten"].tap()
            let sessions = app.buttons.matching(identifier: "session")
            XCTAssertEqual(sessions.count, 1)
            sessions.firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["detailRideTime"].firstMatch.waitForExistence(timeout: 6))
        }
    }
#endif
