// Opt in only on a dedicated, authorized simulator. Exercise ActivityKit's
// real pending -> active transition without changing the device clock.
#if targetEnvironment(simulator) && SKI_ACTIVITY_CHECK
    import ActivityKit
    import XCTest

    @testable import SkiApp

    @available(iOS 26, *)
    @MainActor final class SkiDaySystemTests: XCTestCase {
        func testNativeSchedulingActivationAndCancellation() async throws {
            let date = Date.now
            let utc = Int(date.timeIntervalSince1970) % 86400
            var offset = 36000 - utc - 20
            if offset < -43200 { offset += 86400 }
            var local = Calendar(identifier: .gregorian)
            local.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: offset))
            let window = SkiDayWindow(day: date, calendar: local)
            XCTAssertTrue((15...25).contains(window.start.timeIntervalSince(date)))
            let preferences = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
            let service = RecordingController(repository: InMemoryRepository(), source: TimerSource(), filter: GPSFilter())
            let live = RecordingLiveActivity(preferences: preferences, calendar: { local })
            live.setSkiDay(true)
            live.sync(service.snapshot, estimate: nil)
            let pending = Activity<RecordingAttributes>.activities.filter { $0.activityState == .pending }
            XCTAssertEqual(pending.count, 1)
            let item = try XCTUnwrap(pending.first)
            XCTAssertEqual(item.content.staleDate, window.end)
            XCTAssertEqual(item.content.state.window, window)
            let second = RecordingLiveActivity(preferences: preferences, calendar: { local })
            second.sync(service.snapshot, estimate: nil, becameActive: true)
            XCTAssertEqual(Activity<RecordingAttributes>.activities.count, 1)
            for _ in 0..<40 where item.activityState == .pending { try await Task.sleep(for: .seconds(1)) }
            XCTAssertEqual(item.activityState, .active)
            second.sync(service.snapshot, estimate: nil, becameActive: true)
            await second.flush()
            XCTAssertEqual(second.startWindow(ticket: item.attributes.sessionID), window)
            XCTAssertEqual(Activity<RecordingAttributes>.activities.filter { $0.activityState == .active }.count, 1)
            XCTAssertEqual(Activity<RecordingAttributes>.activities.filter { $0.activityState == .pending }.count, 1)
            second.setSkiDay(false)
            second.sync(service.snapshot, estimate: nil)
            await second.flush()
            for _ in 0..<10 where !Activity<RecordingAttributes>.activities.isEmpty {
                try await Task.sleep(for: .milliseconds(200))
            }
            XCTAssertTrue(Activity<RecordingAttributes>.activities.isEmpty)
        }
    }
#endif
