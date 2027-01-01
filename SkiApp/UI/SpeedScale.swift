import SwiftUI

/// The chart and the trace both use filtered point speeds, including measured stops.
enum SpeedScale {
    static func kmh(_ point: TrackPoint) -> Double? {
        guard let speed = point.speedMps, (0...55).contains(speed),
            let accuracy = point.speedAccuracyMps, (0...3).contains(accuracy)
        else { return nil }
        return speed * 3.6
    }

    struct RGB: Equatable {
        let red, green, blue: Double

        init(_ red: Double, _ green: Double, _ blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        var color: Color { Color(red: red, green: green, blue: blue) }

        func mixed(with other: RGB, fraction: Double) -> RGB {
            RGB(
                red + (other.red - red) * fraction,
                green + (other.green - green) * fraction,
                blue + (other.blue - blue) * fraction)
        }
    }

    static let stops: [(kmh: Double, rgb: RGB)] = [
        (0, RGB(0.94, 0.16, 0.21)), (20, RGB(1, 0.49, 0.04)),
        (40, RGB(1, 0.86, 0.05)), (60, RGB(0.02, 0.77, 0.38)),
    ]
    static let unknown = RGB(0.57, 0.57, 0.57)
    static let outline = Color(red: 0.04, green: 0.12, blue: 0.22)

    static func rgb(_ kmh: Double?) -> RGB {
        guard let kmh, kmh.isFinite, kmh >= 0 else { return unknown }
        for (lower, upper) in zip(stops, stops.dropFirst()) where kmh < upper.kmh {
            let fraction = (kmh - lower.kmh) / (upper.kmh - lower.kmh)
            return lower.rgb.mixed(with: upper.rgb, fraction: fraction)
        }
        return stops[stops.count - 1].rgb
    }

    // Keep intermediate hues even when two consecutive fixes span multiple stops.
    // Speeds above the scale still occupy their full share of the segment.
    static func gradient(from start: Double, to end: Double) -> Gradient {
        var result = [Gradient.Stop(color: rgb(start).color, location: 0)]
        for stop in stops where min(start, end) < stop.kmh && stop.kmh < max(start, end) {
            result.append(.init(color: stop.rgb.color, location: (stop.kmh - start) / (end - start)))
        }
        result.append(.init(color: rgb(end).color, location: 1))
        return Gradient(stops: result.sorted { $0.location < $1.location })
    }
}
