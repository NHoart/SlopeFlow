import SwiftUI

@main struct SkiApp: App {
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"
    // Intents live in the app target. Either launch path may get here first.
    static let sharedModel = makeModel()
    private let model = SkiApp.sharedModel

    private static func makeModel() -> AppModel {
        #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let index = args.firstIndex(of: "-skiFixture") {
                let name = args.dropFirst(index + 1).first
                if name == "statistics" {
                    let rides = SkiFixtures.statistics(start: SkiFixtures.t0.addingTimeInterval(86_400))
                    let route = rides[0].legs.map { $0.map { Piste.Coordinate(latitude: $0.latitude, longitude: $0.longitude) } }
                    let piste = Piste(id: UUID(), name: "Blau", referenceRoute: route)
                    let data = [rides[1], rides[0].assigned(to: piste.id), SkiFixtures.day]
                    return model(InMemoryRepository(data, pistes: [piste]), TimerSource())
                }
                if name == "localCoverage" {
                    let (piste, runs) = SkiFixtures.localCoverageProfile()
                    return model(InMemoryRepository(runs, pistes: [piste]), TimerSource())
                }
                if name == "staggeredProfile" {
                    let (piste, runs) = SkiFixtures.staggeredProfile()
                    return model(InMemoryRepository(runs, pistes: [piste]), TimerSource())
                }
                if name == "partialProfile" || name == "shortProfile" {
                    let (piste, runs) = name == "shortProfile" ? SkiFixtures.shortProfile() : SkiFixtures.partialProfile()
                    return model(InMemoryRepository(runs, pistes: [piste]), TimerSource())
                }
                if name == "satellite" { return model(SkiFixtures.satelliteRepository(), TimerSource()) }
                if name == "isolatedHeight" {
                    return model(SkiFixtures.satelliteRepository(isolatedHeightGap: true), TimerSource())
                }
                if name == "relief" || name == "reliefMissing" {
                    return model(SkiFixtures.reliefRepository(missing: name == "reliefMissing"), TimerSource())
                }
                let data =
                    name == "day" ? [SkiFixtures.day] : name == "interrupted" ? [SkiFixtures.interrupted] : []
                if name == "dropout" {
                    return model(
                        InMemoryRepository(), ReplaySource(events: SkiFixtures.dropout),
                        now: { SkiFixtures.t0 })
                }
                if name == "pisteWriteFailures" {
                    return model(
                        InMemoryRepository(failOnce: [.finish, .edit]),
                        ReplaySource(events: SkiFixtures.movingReplay), now: { SkiFixtures.t0 })
                }
                if name == "denied" {
                    return model(InMemoryRepository(), ReplaySource(events: SkiFixtures.denied))
                }
                return model(InMemoryRepository(data, now: Date.init), TimerSource())
            }
            if let index = args.firstIndex(of: "-skiTestStore") {
                guard let value = args.dropFirst(index + 1).first, let id = UUID(uuidString: value)
                else { return model(InMemoryRepository(), TimerSource()) }
                let folder = URL.applicationSupportDirectory.appending(path: "Tests/" + id.uuidString)
                let repository = FileSessionRepository(directory: folder)
                if args.contains("-skiTestGPS") {
                    return model(repository, CoreLocationSource())
                }
                if args.contains("-skiTestPartialTurns") {
                    let replay = TurnReplay(amplitude: 20, poorFix: 25)
                    return model(repository, ReplaySource(events: replay.events), now: { SkiFixtures.t0 })
                }
                if args.contains("-skiTestMotionReplay") {
                    let replay = TurnReplay()
                    return model(repository, ReplaySource(events: replay.events), motion: replay, now: { SkiFixtures.t0 })
                }
                if args.contains("-skiTestMovingReplay") {
                    return model(repository, ReplaySource(events: SkiFixtures.movingReplay), now: { SkiFixtures.t0 })
                }
                if args.contains("-skiTestStopReplay") {
                    return model(repository, ReplaySource(events: SkiFixtures.stopReplay), now: { SkiFixtures.t0 })
                }
                if args.contains("-skiTestDropout") {
                    return model(repository, ReplaySource(events: SkiFixtures.dropout), now: { SkiFixtures.t0 })
                }
                if args.contains("-skiTestReplay") {
                    return model(repository, ReplaySource(events: SkiFixtures.replay), now: { SkiFixtures.t0 })
                }
                return model(repository, TimerSource())
            }
        #endif
        return model(FileSessionRepository(), CoreLocationSource(), motion: CoreMotionSource())
    }

    private static func model(
        _ repository: any SessionRepository, _ source: any LocationSource,
        motion: (any TurnMotionSource)? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) -> AppModel {
        let service = RecordingController(
            repository: repository, source: source, filter: GPSFilter(), motion: motion,
            countdown: RecordingCountdown(), now: now)
        #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let index = args.firstIndex(of: "-skiTestStore"), let key = args.dropFirst(index + 1).first,
                let preferences = UserDefaults(suiteName: "SkiTest." + key) {
                return AppModel(service: service, repository: repository, activity: RecordingLiveActivity(preferences: preferences))
            }
        #endif
        return AppModel(service: service, repository: repository, activity: RecordingLiveActivity())
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack {
                    DashboardView()
                        .toolbar {
                            if model.recording.state == .recording && model.recording.access != .undetermined {
                                NavigationLink {
                                    LiveRouteView()
                                } label: {
                                    Label("Live-Route", systemImage: "map")
                                }
                                .accessibilityIdentifier("liveRoute")
                            }
                        }
                }
                .tabItem { Label("Aufnahme", systemImage: "figure.skiing.downhill") }
                NavigationStack { HistoryView() }
                    .tabItem { Label("Meine Fahrten", systemImage: "clock.arrow.circlepath") }
                NavigationStack { StatisticsView() }
                    .tabItem { Label("Statistik", systemImage: "chart.bar.fill") }
                NavigationStack { SettingsView() }
                    .tabItem { Label("Einstellungen", systemImage: "gearshape") }
            }
            .accessibilityHidden(model.recording.countdownSeconds != nil)
            .overlay {
                if let seconds = model.recording.countdownSeconds {
                    CountdownView(seconds: seconds, cancel: model.cancelStart)
                }
            }
            .overlay(alignment: .top) {
                if let notice = model.shortcutNotice {
                    Text(notice.rawValue)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                        .padding(.horizontal)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("shortcutNotice")
                        .task(id: notice) {
                            UIAccessibility.post(notification: .announcement, argument: notice.rawValue)
                            try? await Task.sleep(for: .seconds(5))
                            if !Task.isCancelled { model.shortcutNotice = nil }
                        }
                }
            }
            .modifier(PisteChoicePresentation())
            .environment(model)
            .tint(SkiTheme.accent)
            .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
            .task { await model.restore() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                model.becameActive()
            }
            .onChange(of: phase) { _, value in
                if value == .active { model.becameActive() }
                if value == .background {
                    model.enteredBackground()
                    Task { await model.background() }
                }
            }
        }
    }
}

private struct LiveRouteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section("GPS-Route · Norden oben") {
                Text(model.recording.signalText).accessibilityIdentifier("liveSignal")
                RouteView(legs: model.liveLegs)
            }.skiRowBackground()
            IssueView()
            Button(role: .destructive) {
                Task { await model.stop() }
            } label: {
                Label("Stopp", systemImage: "stop.fill").font(.title2.bold())
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .tint(SkiTheme.danger)
            .disabled(model.busy || model.recording.state != .recording)
            .accessibilityIdentifier("liveStop")
            .skiRowBackground()
        }
        .skiListBackground()
        .navigationTitle("Live-Route")
        .onChange(of: model.recording.state) { _, state in
            if state != .recording { dismiss() }
        }
    }
}
