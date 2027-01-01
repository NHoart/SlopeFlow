import MapKit
import SwiftUI

/// Mode belongs to this drawing only. In particular a live route, another
/// comparison slot or a newly opened session never inherits a map request.
struct RouteDisplay<Offline: View, Satellite: View>: View {
    @ViewBuilder let offline: () -> Offline
    @ViewBuilder let satellite: () -> Satellite
    @State private var imagery = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Kartenansicht", selection: $imagery) {
                Text("Offline").tag(false)
                Text("Satellit").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("routeMode")
            Text("Satellit benötigt Internet · Apple Karten")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if imagery && phase != .background {
                satellite()
            } else {
                offline()
            }
        }
    }
}

extension Piste.Coordinate {
    init(_ fix: TrackPoint) {
        self.init(latitude: fix.latitude, longitude: fix.longitude)
    }

    var mapPoint: MKMapPoint {
        MKMapPoint(CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
    }
}

/// MapKit's flat, unpitched map is a rotated and scaled Mercator plane.
/// Sample two on-screen points per camera update, so even off-screen endpoints
/// project correctly and a crossing segment stays visible when zooming in.
struct SatelliteProjection {
    let center: MKMapPoint
    let screenCenter: CGPoint
    private let x, y: Double

    init?(center: MKMapPoint, right: MKMapPoint, size: CGSize) {
        let dx = (right.x - center.x).remainder(dividingBy: MKMapSize.world.width)
        let dy = right.y - center.y
        let factor = size.width / 4 / (dx * dx + dy * dy)
        guard factor.isFinite, factor > 0 else { return nil }
        self.center = center
        screenCenter = CGPoint(x: size.width / 2, y: size.height / 2)
        x = dx * factor
        y = dy * factor
    }

    func project(_ coordinate: Piste.Coordinate) -> CGPoint {
        let point = coordinate.mapPoint
        let dx = (point.x - center.x).remainder(dividingBy: MKMapSize.world.width)
        let dy = point.y - center.y
        return CGPoint(x: screenCenter.x + x * dx + y * dy, y: screenCenter.y - y * dx + x * dy)
    }

    static func frame(for legs: [[Piste.Coordinate]]) -> MKMapRect? {
        guard let origin = legs.lazy.compactMap(\.first).first else { return nil }
        let anchor = origin.mapPoint.x
        var bounds = MKMapRect.null
        for fix in legs.joined() {
            let point = fix.mapPoint
            guard (-180...180).contains(fix.longitude), (0...MKMapSize.world.height).contains(point.y),
                (-85.05112878...85.05112878).contains(fix.latitude)
            else { return nil }
            let x = anchor + (point.x - anchor).remainder(dividingBy: MKMapSize.world.width)
            bounds = bounds.union(MKMapRect(x: x, y: point.y, width: 0, height: 0))
        }
        let minimum = 100 * MKMapPointsPerMeterAtLatitude(origin.latitude)
        let width = max(minimum, bounds.width * 1.5)
        let height = max(minimum, bounds.height * 1.5)
        return MKMapRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }
}

struct SatelliteMap<Drawing: View>: View {
    let legs: [[Piste.Coordinate]]
    let summary: String
    let select: ((Int?) -> Void)?
    private let frame: MKMapRect?
    @ViewBuilder let drawing: (SatelliteProjection, [[CGPoint]], CGSize) -> Drawing
    @State private var projection: SatelliteProjection?
    @State private var position: MapCameraPosition

    init(legs: [[Piste.Coordinate]], summary: String, select: ((Int?) -> Void)? = nil,
         @ViewBuilder drawing: @escaping (SatelliteProjection, [[CGPoint]], CGSize) -> Drawing) {
        self.legs = legs
        self.summary = summary
        self.select = select
        self.drawing = drawing
        frame = SatelliteProjection.frame(for: legs)
        _position = State(initialValue: frame.map(MapCameraPosition.rect) ?? .automatic)
    }

    var body: some View {
        if let frame {
            GeometryReader { geometry in
                let size = geometry.size
                MapReader { proxy in
                    Map(position: $position, interactionModes: [.pan, .zoom, .rotate]) {}
                        .mapStyle(.imagery(elevation: .flat))
                        .mapControls { MapCompass() }
                        .onMapCameraChange(frequency: .continuous) { _ in
                            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                            let right = CGPoint(x: size.width * 0.75, y: size.height / 2)
                            guard let a = proxy.convert(middle, from: .local),
                                  let b = proxy.convert(right, from: .local) else { return }
                            projection = SatelliteProjection(center: MKMapPoint(a), right: MKMapPoint(b), size: size)
                        }
                        .overlay {
                            if let projection {
                                let points = legs.map { $0.map(projection.project) }
                                drawing(projection, points, size)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                                    // Keep the map provider's attribution clear.
                                    .mask(Rectangle().padding(.bottom, 32))
                            }
                        }
                        .simultaneousGesture(SpatialTapGesture().onEnded { event in
                            guard let select, let projection, event.location.y < size.height - 32 else { return }
                            select(MarkerRoute.nearest(to: event.location, points: legs.joined().map(projection.project)))
                        })
                        .accessibilityIdentifier("satelliteMap")
                }
            }
            .frame(height: 310)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            Button {
                position = .rect(frame)
            } label: {
                Label("Ganze Strecke zeigen", systemImage: "viewfinder").font(.subheadline)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityValue(summary)
            .accessibilityHint("Satellitenansicht zentrieren und nach Norden ausrichten")
            .accessibilityIdentifier("fitRoute")
        } else {
            Label("Keine darstellbaren GPS-Punkte. Wähle Offline.", systemImage: "location.slash")
        }
    }
}
