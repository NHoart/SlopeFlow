#if DEBUG
    import Foundation

    enum SkiFixtures {
        static let empty: [SkiSession] = []
        static let t0 = Date(timeIntervalSince1970: 1_768_467_600)
        private static func id(_ value: Int) -> UUID {
            UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
        }

        // The hole crosses 500 horizontal metres and 200 m in altitude.
        // Neither endpoint delta is a measurement of that interval.
        static func statistics(start: Date = t0) -> [SkiSession] {
            func leg(_ offset: Int, _ seconds: Int, _ speed: Int, _ distance: Int, _ height: Int) -> [TrackPoint] {
                (0...seconds).map { t in
                    TrackPoint(id: id(90_000 + offset + t), timestamp: start.addingTimeInterval(Double(offset + t)),
                        latitude: Double(distance + speed * t) / 111_195, longitude: 0,
                        horizontalAccuracyM: 3, altitudeM: Double(height - t), verticalAccuracyM: 2,
                        speedMps: Double(speed), speedAccuracyMps: 0.5,
                        distanceDeltaM: t == 0 ? 0 : Double(speed), altitudeDeltaM: t == 0 ? nil : -1,
                        startsLeg: t == 0)
                }
            }
            let top = leg(0, 30, 10, 0, 1800)
            let bottom = leg(90, 20, 5, 800, 1570)
            let whole = leg(300, 60, 15, 0, 1800)
            let gap = Gap(from: top.last!.timestamp, to: bottom[0].timestamp, reason: .signalLost)
            return [
                SkiSession(id: id(801), startedAt: start, endedAt: bottom.last!.timestamp, timeZoneID: "Europe/Vienna",
                           points: top + bottom, gaps: [gap], overrides: []),
                SkiSession(id: id(802), startedAt: whole[0].timestamp, endedAt: whole.last!.timestamp,
                           timeZoneID: "Europe/Vienna", points: whole, gaps: [], overrides: [])
            ]
        }

        private static func point(_ second: Int) -> TrackPoint {
            let down = Double(min(60, second))
            let up = Double(min(40, max(0, second - 60)))
            let speed: Double = second <= 60 ? 8 : second <= 100 ? 4 : 0
            return TrackPoint(
                id: id(1000 + second), timestamp: t0.addingTimeInterval(Double(second)),
                latitude: 47 + (down * 8 + up * 4) / 111195, longitude: 11,
                horizontalAccuracyM: 2, altitudeM: 1800 - down + up, verticalAccuracyM: 1,
                speedMps: speed, speedAccuracyMps: 0.5, distanceDeltaM: second == 0 ? 0 : speed,
                altitudeDeltaM: second == 0 ? nil : second <= 60 ? -1 : second <= 100 ? 1 : 0,
                startsLeg: second == 0)
        }

        static let day = SkiSession(
            id: id(1), startedAt: t0, endedAt: t0.addingTimeInterval(120),
            timeZoneID: "Europe/Zurich", points: (0...120).map(point), gaps: [], overrides: [])
        // Six assigned descents. Five have an isolated weak fix, one has
        // a real interruption. The first is also the catalog reference.
        static func partialProfile() -> (Piste, [SkiSession]) {
            let pisteID = id(53)
            let runs = (0..<6).map { index -> SkiSession in
                let start = t0.addingTimeInterval(Double(index * 180))
                let broken = index == 5
                let points = (0...60).compactMap { i -> TrackPoint? in
                    if broken && (28...32).contains(i) { return nil }
                    let first = i == 0 || (broken && i == 33)
                    let accuracy = !broken && i == 30 ? Double(14 + index) : 8
                    return TrackPoint(
                        id: id(7000 + 100 * index + i), timestamp: start.addingTimeInterval(Double(i)),
                        latitude: 47 + Double(i * 8) / 111_195, longitude: 11 + Double(index) / 100_000,
                        horizontalAccuracyM: accuracy, altitudeM: 1800 - Double(i), verticalAccuracyM: 2,
                        speedMps: 8, speedAccuracyMps: 0.5, distanceDeltaM: first ? 0 : 8,
                        altitudeDeltaM: first ? nil : -1, startsLeg: first)
                }
                let gap = Gap(from: start.addingTimeInterval(27), to: start.addingTimeInterval(33), reason: .signalLost)
                return SkiSession(id: id(10 + index), startedAt: start, endedAt: points.last!.timestamp,
                                  timeZoneID: day.timeZoneID, points: points, gaps: broken ? [gap] : [],
                                  overrides: [], pisteID: pisteID)
            }
            let route = runs[0].points.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
            return (Piste(id: pisteID, name: "West", referenceRoute: [route]), runs)
        }

        // Two assigned descents lose a different fix. The last reliable
        // fix on the first leg and the first on the other overlap by 1 m.
        static func staggeredProfile() -> (Piste, [SkiSession]) {
            let pisteID = id(54)
            let runs = [30, 28].enumerated().map { index, weak in
                let start = t0.addingTimeInterval(Double(index * 180))
                var previous = 0.0
                var points: [TrackPoint] = []
                for i in 0...60 {
                    let y = i == 29 ? (index == 0 ? 234.0 : 233.0) : min(478, Double(i * 8))
                    let step = y - previous
                    previous = y
                    points.append(TrackPoint(
                        id: UUID(), timestamp: start.addingTimeInterval(Double(i)),
                        latitude: y / 111_195, longitude: Double(index * 8) / 111_195,
                        horizontalAccuracyM: i == weak ? 25 : 3, altitudeM: 1200 - y / 5,
                        verticalAccuracyM: 2, speedMps: step, speedAccuracyMps: 1, distanceDeltaM: step,
                        altitudeDeltaM: i == 0 ? nil : -step / 5, startsLeg: i == 0))
                }
                let edit = SegmentOverride(startPointID: points[0].id, endPointID: points[60].id, kind: .descent)
                return SkiSession(id: UUID(), startedAt: start, endedAt: points.last!.timestamp,
                                  timeZoneID: day.timeZoneID, points: points, gaps: [], overrides: [edit], pisteID: pisteID)
            }
            let reference = runs[0].points.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
            return (Piste(id: pisteID, name: "Versatz", referenceRoute: [reference]), runs)
        }

        // The short ride cannot be used for whole-run comparisons but it
        // follows the same piste through the reference ride's GPS outage.
        static func localCoverageProfile() -> (Piste, [SkiSession]) {
            let (piste, runs) = partialProfile()
            let source = runs.last!
            let reference = source.legs.map { $0.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) } }
            let points = (12...48).map(point)
            let short = SkiSession(id: UUID(), startedAt: points[0].timestamp, endedAt: points.last!.timestamp,
                timeZoneID: day.timeZoneID, points: points, gaps: [], overrides: [], pisteID: piste.id)
            return (Piste(id: piste.id, name: "Passage", referenceRoute: reference), [source, short])
        }

        // A saved piste with a 10 m separation between two measured traces
        // and a third, independent session with a dropout and a short stop.
        static func satelliteRepository(isolatedHeightGap: Bool = false) -> InMemoryRepository {
            let pisteID = id(50)
            func run(_ number: Int, east: Double, broken: Bool = false) -> SkiSession {
                let start = t0.addingTimeInterval(Double(number * 300))
                var meters = 0.0
                var points: [TrackPoint] = []
                for second in 0...80 {
                    let stopped = broken && (20...23).contains(second)
                    let speed = broken ? (stopped ? 0 : Double(4 + second % 16)) : 8
                    if second > 0 { meters += speed }
                    if broken && (42...56).contains(second) { continue }
                    let first = second == 0 || (broken && second == 57)
                    let missing = broken && (61...67).contains(second)
                    points.append(TrackPoint(
                        id: id(5000 + 100 * number + second), timestamp: start.addingTimeInterval(Double(second)),
                        latitude: 47 + meters / 111_195, longitude: 11 + east / (111_195 * cos(47 * .pi / 180)),
                        horizontalAccuracyM: 2, altitudeM: isolatedHeightGap && second == 40 ? nil : 1800 - meters / 8,
                        verticalAccuracyM: 1,
                        speedMps: missing ? nil : speed, speedAccuracyMps: missing ? nil : 0.5,
                        distanceDeltaM: first ? 0 : speed, altitudeDeltaM: first ? nil : -speed / 8,
                        startsLeg: first))
                }
                let gap = Gap(from: start.addingTimeInterval(41), to: start.addingTimeInterval(57), reason: .signalLost)
                return SkiSession(id: id(number), startedAt: start, endedAt: start.addingTimeInterval(80),
                                  timeZoneID: day.timeZoneID, points: points, gaps: broken ? [gap] : [],
                                  overrides: [], pisteID: broken ? nil : pisteID)
            }
            let a = run(6, east: 0)
            let reference = a.points.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
            let marker = PisteMarker(id: id(51), coordinate: reference[30], category: .viewpoint, name: "Felsen", note: nil)
            let piste = Piste(id: pisteID, name: "Nord", referenceRoute: [reference], markers: [marker])
            return InMemoryRepository([a, run(7, east: 10), run(8, east: 0, broken: true)], pistes: [piste])
        }

        // Manually classified descents keep the 2D reference usable even
        // when legacy or low-quality altitude readings prevent a 3D estimate.
        static func reliefRepository(missing: Bool) -> InMemoryRepository {
            let pisteID = id(52)
            let runs = [0.0, 11.0].enumerated().map { index, side in
                let start = t0.addingTimeInterval(Double(index * 300))
                var points: [TrackPoint] = []
                var last = 0.0
                for i in 0...80 {
                    let t = Double(i)
                    let east = 52 * sin(t * .pi / 40) + side * 0.65 * sin(t * .pi / 40)
                    let distance = hypot(east - last, 8)
                    last = east
                    let absent = missing ? index == 0 : (36...42).contains(i)
                    points.append(TrackPoint(
                        id: id(6000 + 100 * index + i), timestamp: start.addingTimeInterval(t),
                        latitude: 47 - 8 * t / 111_195, longitude: 11 + (east + side) / (111_195 * cos(47 * .pi / 180)),
                        horizontalAccuracyM: 2, altitudeM: absent ? nil : 1960 - 2 * t + 7 * sin(t * .pi / 20),
                        verticalAccuracyM: absent ? nil : (missing ? 25 : 2),
                        speedMps: distance, speedAccuracyMps: 0.5, distanceDeltaM: i == 0 ? 0 : distance,
                        altitudeDeltaM: nil, startsLeg: i == 0))
                }
                let edit = SegmentOverride(startPointID: points[0].id, endPointID: points[80].id, kind: .descent)
                return SkiSession(id: id(3 + index), startedAt: start, endedAt: points.last!.timestamp,
                                  timeZoneID: day.timeZoneID, points: points, gaps: [], overrides: [edit], pisteID: pisteID)
            }
            let route = runs[0].points.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
            return InMemoryRepository(runs, pistes: [Piste(id: pisteID, name: "Süd", referenceRoute: [route])])
        }

        static let interrupted = SkiSession(
            id: id(2), startedAt: t0, endedAt: nil,
            timeZoneID: day.timeZoneID, points: Array(day.points.prefix(31)), gaps: [], overrides: [])

        private static func segment(_ start: Int, _ end: Int, _ kind: SegmentKind) -> Segment {
            Segment(
                id: id(start + 1000), startPointID: id(start + 1000), endPointID: id(end + 1000),
                detected: kind, effective: kind)
        }

        static let dayAnalysis = Analysis(
            segments: [
                segment(0, 60, .descent), segment(60, 100, .lift),
                segment(100, 120, .pause),
            ],
            metrics: Metrics(
                rideSeconds: 60, distanceM: 480, descentM: 60,
                ascentM: 40, averageMps: 8, confirmedMaxMps: 8, runCount: 1))

        static let replay: [SourceEvent] = day.points.map { point in
            .sample(
                LocationSample(
                    timestamp: point.timestamp, latitude: point.latitude, longitude: 11,
                    horizontalAccuracyM: 2, altitudeM: point.altitudeM!, verticalAccuracyM: 1,
                    speedMps: point.speedMps!, speedAccuracyMps: 0.5),
                receivedAt: point.timestamp.addingTimeInterval(0.2))
        }
        // Sequences of stationary fixes span 3 s, 15 s and 2 s respectively.
        static let stopReplay = downhill(through: 108, rests: [21...24, 49...64, 85...87])
        // Six seconds to pack the phone, two 20 s descents with a stop
        // in between, then five seconds until the recording ends.
        static let movingReplay = downhill(through: 55, rests: [0...6, 27...30, 51...55])

        private static func downhill(through end: Int, rests: [ClosedRange<Int>]) -> [SourceEvent] {
            var moving = 0.0
            return (0...end).map { second in
                let stopped = rests.contains { $0.contains(second) }
                if second > 0 && !stopped { moving += 1 }
                let time = t0.addingTimeInterval(Double(second))
                let sample = LocationSample(
                    timestamp: time, latitude: 47 + moving * 8 / 111_195, longitude: 11,
                    horizontalAccuracyM: 2, altitudeM: 1800 - moving, verticalAccuracyM: 1,
                    speedMps: stopped ? 0 : 8, speedAccuracyMps: 0.5)
                return .sample(sample, receivedAt: time.addingTimeInterval(0.2))
            }
        }

        static let dropout = replay.enumerated().filter { !(21...40).contains($0.offset) }.map(\.element)
        static let denied: [SourceEvent] = [.access(.denied)]
    }

    @MainActor final class ReplaySource: LocationSource {
        private(set) var access: Access
        private let events: [SourceEvent]
        private var output: AsyncStream<SourceEvent>.Continuation?
        private(set) var starts = 0

        init(events: [SourceEvent], access: Access? = nil) {
            self.events = events
            self.access = access ?? (events == SkiFixtures.denied ? .denied : .precise)
        }

        func requestAccess() async -> Access { access }
        func start() throws -> AsyncStream<SourceEvent> {
            starts += 1
            let pair = AsyncStream<SourceEvent>.makeStream()
            output = pair.continuation
            for event in events { send(event) }
            return pair.stream
        }

        func send(_ event: SourceEvent) { output?.yield(event) }
        func stop() {
            output?.finish()
            output = nil
        }
    }

    actor InMemoryRepository: CheckpointReading, PisteRepository {
        private var routes: [Piste] = []
        private var sessions: [SkiSession]
        private var dates: [UUID: Date] = [:]
        private let now: @Sendable () -> Date
        private var failWrites = false

        enum Write: Hashable { case finish, edit }
        private var failOnce: Set<Write>

        init(_ sessions: [SkiSession] = [], pistes: [Piste] = [], failOnce: Set<Write> = [],
             now: @escaping @Sendable () -> Date = { SkiFixtures.t0 }) {
            self.failOnce = failOnce
            self.routes = pistes
            self.sessions = sessions
            self.now = now
        }

        func pistes() -> [Piste] { routes }
        func apply(_ edit: PisteEdit) throws {
            if failWrites || failOnce.remove(.edit) != nil { throw RecordingIssue.storage }
            let update = try PisteUpdate(edit, pistes: routes, sessions: sessions)
            for entry in update.assignments {
                if let index = sessions.firstIndex(where: { $0.id == entry.sessionID }) {
                    sessions[index] = sessions[index].assigned(to: entry.after)
                }
            }
            routes = update.pistes
        }

        func simulateWriteFailure(_ enabled: Bool) { failWrites = enabled }
        func list() -> [SkiSession] { sessions.sorted { $0.startedAt > $1.startedAt } }
        func load(id: UUID) -> SkiSession? { sessions.first { $0.id == id } }
        func unfinished() -> SkiSession? { sessions.first { $0.endedAt == nil } }
        func checkpoint(id: UUID) -> Date? { dates[id] ?? load(id: id)?.points.last?.timestamp }
        func save(_ session: SkiSession) throws {
            if failWrites || (session.endedAt != nil && failOnce.remove(.finish) != nil) {
                throw RecordingIssue.storage
            }
            if let id = session.pisteID, !routes.contains(where: { $0.id == id }) {
                throw RecordingIssue.invalidState
            }
            if let stored = load(id: session.id), !session.canReplaceAssignment(of: stored) {
                throw RecordingIssue.invalidState
            }
            if session.endedAt == nil, let open = unfinished(), open.id != session.id {
                throw RecordingIssue.invalidState
            }
            delete(id: session.id)
            sessions.append(session)
            dates[session.id] = max(now(), session.startedAt)
        }
        func delete(id: UUID) {
            sessions.removeAll { $0.id == id }
            dates[id] = nil
        }
        func deleteAll() {
            sessions = []
            dates = [:]
        }
    }
#endif
