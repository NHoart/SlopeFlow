import Foundation

/// One result per effective descent, in analyzer order. Keep the segment even
/// when its points cannot support an estimate. No stored or live counters.
struct TurnReport: Equatable, Sendable {
    struct Descent: Identifiable, Equatable, Sendable {
        let segment: Segment
        let interval: DateInterval?
        let count: Int?
        let isPartial: Bool
        let motionAssisted: Bool
        var id: UUID { segment.id }
    }

    let descents: [Descent]
    let hasBreaks: Bool

    var total: Int? {
        guard !hasBreaks, !descents.isEmpty else { return nil }
        var sum = 0
        for descent in descents {
            guard !descent.isPartial, let count = descent.count else { return nil }
            sum += count
        }
        return sum
    }

    /// Only observed arcs, never extrapolated to missing time. Keep a
    /// missing estimate distinct from a measured straight descent.
    var partialCount: Int? {
        guard total == nil else { return nil }
        let count = descents.compactMap(\.count).reduce(0, +)
        return count > 0 ? count : nil
    }

    /// Adjacent corrections retain separate segment IDs, even if they share
    /// a boundary fix. A lift, pause, unknown section or gap ends the group.
    var continuousDescents: [[Descent]] {
        var groups: [[Descent]] = []
        for descent in descents {
            if let previous = groups.last?.last, previous.interval != nil, descent.interval != nil,
                previous.segment.endPointID == descent.segment.startPointID {
                groups[groups.count - 1].append(descent)
            } else {
                groups.append([descent])
            }
        }
        return groups
    }
}

enum TurnEstimator {
    static func report(for session: SkiSession, analysis: Analysis) -> TurnReport? {
        guard session.endedAt != nil else { return nil }
        let legs = session.legs
        var position: [UUID: (leg: Int, index: Int)] = [:]
        for (leg, points) in legs.enumerated() {
            for (index, point) in points.enumerated() {
                position[point.id] = (leg, index)
            }
        }
        let descents = analysis.segments.filter { $0.effective == .descent }.map { segment in
            guard let start = position[segment.startPointID], let end = position[segment.endPointID],
                start.leg == end.leg, start.index < end.index
            else {
                return TurnReport.Descent(
                    segment: segment, interval: nil, count: nil, isPartial: false, motionAssisted: false)
            }

            // Both boundary fixes are needed for [start, end). The distance
            // delta *at* start belongs to the preceding section.
            let leg = legs[start.leg]
            let interval = DateInterval(start: leg[start.index].timestamp, end: leg[end.index].timestamp)
            let estimate = estimate(leg[start.index...end.index])
            return TurnReport.Descent(
                segment: segment, interval: interval, count: estimate?.count,
                isPartial: estimate?.incomplete ?? false, motionAssisted: estimate?.motionAssisted ?? false)
        }
        return TurnReport(
            descents: descents,
            hasBreaks: !session.gaps.isEmpty || legs.count > 1 || position.count != session.points.count)
    }

    private typealias Position = SIMD2<Double>

    private static func length(_ vector: Position) -> Double {
        hypot(vector.x, vector.y)
    }

    struct Estimate {
        var indices: [Int] = []
        var count: Int { indices.count }
        var motionAssisted = false
        var incomplete = false
    }

    private struct Fix {
        let index: Int
        let time: Double
        let accuracy: Double
        let raw: Position
        var location: Position
    }

    // Split before thinning. No chord, smoothing window or yaw interval
    // may use the far side of a rejected measurement.
    static func estimate(_ points: ArraySlice<TrackPoint>) -> Estimate? {
        guard let first = points.first else { return nil }
        let origin = Piste.Coordinate(latitude: first.latitude, longitude: first.longitude)
        var result = Estimate()
        var run: [Fix] = []
        func split() {
            analyze(run, points: points, result: &result)
            result.incomplete = true
            run.removeAll(keepingCapacity: true)
        }
        for i in points.indices {
            let p = points[i]
            guard p.horizontalAccuracyM <= 10,
                  !(p.speedMps.map { $0 < 0.8 } == true && p.distanceDeltaM == 0)
            else {
                split()
                continue
            }
            let time = p.timestamp.timeIntervalSince(first.timestamp)
            let raw = PisteProfilePath.position(.init(latitude: p.latitude, longitude: p.longitude), from: origin)
            if let last = run.last {
                let dt = time - last.time
                if dt > 2.5 || length(raw - last.raw) > 55 * dt + max(last.accuracy, p.horizontalAccuracyM) {
                    split()
                }
            }
            if run.count >= 2 {
                let a = run[run.count - 2], b = run[run.count - 1]
                let fraction = (b.time - a.time) / (time - a.time)
                let residual = length(b.raw - (a.raw + (raw - a.raw) * fraction))
                // A long but consistent step can reflect speed. Require
                // displacement beyond half the span to reject its midpoint.
                if residual > max(9, 1.8 * b.accuracy, 0.5 * length(raw - a.raw)) {
                    run.removeLast()
                    split()
                }
            }
            run.append(Fix(index: i, time: time, accuracy: p.horizontalAccuracyM, raw: raw, location: raw))
        }
        analyze(run, points: points, result: &result)
        return result.incomplete && result.count == 0 ? nil : result
    }

    private static func analyze(_ run: [Fix], points: ArraySlice<TrackPoint>, result: inout Estimate) {
        guard let first = run.first, let last = run.last, run.count >= 4, last.time - first.time >= 2.5 else {
            result.incomplete = true
            return
        }
        let recorded = run.dropFirst().reduce(0) { $0 + points[$1.index].distanceDeltaM }
        let reach = run.reduce(0.0) { max($0, length($1.raw - first.raw)) }
        guard recorded >= 18, reach >= 14 else {
            result.incomplete = true
            return
        }

        // Preserve the actual endpoints and sample dense bursts on roughly
        // the same time scale as 1 Hz GPS. Retain every original index for yaw.
        var fixes = [first]
        for i in 1..<(run.count - 1) {
            let tail = fixes[fixes.count - 1]
            if run[i + 1].time - tail.time > 2.5 ||
                (run[i].time - tail.time >= 0.6 && last.time - run[i].time >= 0.4) {
                fixes.append(run[i])
            }
        }
        fixes.append(last)
        // One supported bend can survive between dropouts. The shorter
        // window cannot certify a full count, including a measured zero.
        if fixes.count < 6 || last.time - first.time < 8 || recorded < 35 || reach < 30 {
            result.incomplete = true
        }
        guard fixes.count >= 4 else { return }
        // A persistently uncertain track may show large arcs, but cannot
        // establish that the remaining track was straight.
        if fixes.filter({ $0.accuracy > 8 }).count * 2 > fixes.count { result.incomplete = true }
        for i in 1..<(fixes.count - 1) {
            let a = fixes[i - 1], b = fixes[i], c = fixes[i + 1]
            let fraction = (b.time - a.time) / (c.time - a.time)
            let prediction = a.raw + (c.raw - a.raw) * fraction
            let uncertainty = (1 - fraction) * a.accuracy + fraction * c.accuracy
            let relativeError = (b.accuracy + 1) / (uncertainty + 1)
            let weight = min(0.85, max(0.2, (0.25 + 0.05 * b.accuracy) * relativeError))
            fixes[i].location = b.raw + (prediction - b.raw) * weight
        }
        var covered = IndexSet()
        var angles: [Double] = []
        var start = 0
        for i in fixes.indices {
            let angle = heading(at: i, in: fixes)
            if let angle {
                let previous = angles.last ?? angle
                let delta = angle - previous
                let change = atan2(sin(delta), cos(delta))
                if abs(change) < .pi / 2 {
                    angles.append(previous + change)
                    continue
                }
            }
            countTurns(angles, fixes: fixes[start..<i], points: points, covered: &covered, result: &result)
            result.incomplete = true
            angles.removeAll(keepingCapacity: true)
            start = angle == nil ? i + 1 : i
            if let angle { angles.append(angle) }
        }
        countTurns(angles, fixes: fixes[start...], points: points, covered: &covered, result: &result)
        recoverLocalBows(fixes, points: points, covered: covered, result: &result)
    }

    // The centred bearing at a tight apex can vanish even when both
    // flanks have a stable direction. Look for an independent peak only
    // inside one uninterrupted run. Adjacent arcs may share an endpoint.
    private static func recoverLocalBows(
        _ fixes: [Fix], points: ArraySlice<TrackPoint>, covered: IndexSet, result: inout Estimate
    ) {
        guard fixes.count >= 5 else { return }
        var previous: (peak: Int, end: Int, direction: Double)?
        for i in 2..<(fixes.count - 2) {
            if let previous, i - previous.peak < 3 { continue }
            for radius in 2...3 where i >= radius && i + radius < fixes.count {
                let start = i - radius, end = i + radius
                let interior = fixes[start + 1].index..<(fixes[end - 1].index + 1)
                guard !covered.intersects(integersIn: interior),
                      let bend = supportedBend(fixes[start...end], points: points) else { continue }
                // Consecutive S turns can share a flank. Overlapping
                // windows on a sustained turn must not count it twice.
                if let previous, start < previous.end, previous.direction == bend.direction { continue }
                previous = (i, end, bend.direction)
                result.indices.append(fixes[i].index)
                result.incomplete = true
                if bend.assisted { result.motionAssisted = true }
                break
            }
        }
    }

    private static func supportedBend(
        _ arc: ArraySlice<Fix>, points: ArraySlice<TrackPoint>
    ) -> (direction: Double, assisted: Bool)? {
        let middle = arc.startIndex + arc.count / 2
        let a = arc.first!, peak = arc[middle], b = arc.last!
        let left = peak.raw - a.raw, right = b.raw - peak.raw
        let chord = b.raw - a.raw
        let distance = length(chord)
        let accuracy = arc.reduce(2.0) { max($0, $1.accuracy) }
        guard (2.5...7).contains(b.time - a.time), distance >= max(12, 2 * accuracy),
              min(length(left), length(right)) >= max(10, 2 * accuracy) else { return nil }
        let cross = left.x * right.y - left.y * right.x
        let angle = atan2(abs(cross), left.x * right.x + left.y * right.y) * 180 / .pi
        let height = abs(cross) / distance
        guard (45...135).contains(angle), height >= max(6, 1.6 * accuracy) else { return nil }

        let direction = cross > 0 ? 1.0 : -1.0
        // Two separate shoulders must support the apex in the raw data.
        func offset(_ p: Fix) -> Double {
            let v = p.raw - a.raw
            return direction * (v.x * chord.y - v.y * chord.x) / distance
        }
        let before = offset(arc[middle - 1]), after = offset(arc[middle + 1])
        guard min(before, after) >= 0.5 * accuracy, max(before, after) >= accuracy,
              max(before, after) <= 1.15 * height else { return nil }

        var path = 0.0, measured = 0.0, uncertainty = 0.0
        var hasSpeed = true
        for j in arc.indices.dropFirst() {
            let from = arc[j - 1], to = arc[j]
            let edge = to.raw - from.raw
            let side = j <= middle ? left : right
            let step = length(edge)
            guard step >= 2 * (to.time - from.time),
                  edge.x * side.x + edge.y * side.y >= 0.7 * step * length(side) else { return nil }
            path += step
            for k in (from.index + 1)...to.index {
                let p = points[k]
                if let speed = p.speedMps, speed < 2 { return nil }
                guard let speed = p.speedMps, let error = p.speedAccuracyMps,
                      (3...55).contains(speed), (0...1.5).contains(error)
                else { hasSpeed = false; continue }
                let dt = p.timestamp.timeIntervalSince(points[k - 1].timestamp)
                measured += speed * dt
                uncertainty += error * dt
            }
        }
        // A single step can lag the speed sample. Use the whole integral,
        // with a higher geometric bar if speed coverage is unavailable.
        // Even a perfectly straight track can appear bowed by twice
        // the position error when the ends and the centre drift apart.
        let speedSupportsBow = hasSpeed && height > 2 * accuracy
            && measured - distance > max(0.08 * distance, uncertainty)
            && abs(path - measured) <= 0.25 * measured
        if speedSupportsBow || height > 3 * accuracy { return (direction, false) }

        // Sparse motion data can still cover the apex. Require the two
        // actual intervals on either side, with the same timing, sign
        // and cumulative rotation checks used for a longer turn.
        let core = (middle - 1)...(middle + 1)
        var angles: [Double] = []
        for j in core {
            let v = arc[j + 1].raw - arc[j - 1].raw
            guard length(v) >= max(6, 2 * accuracy) else { return nil }
            let angle = atan2(v.y, v.x)
            let previous = angles.last ?? angle
            let change = atan2(sin(angle - previous), cos(angle - previous))
            guard direction * change >= 0, abs(change) < .pi / 2 else { return nil }
            angles.append(previous + change)
        }
        guard corroborated(points, arc: arc[core], angles: angles[...], direction: direction) else { return nil }
        return (direction, true)
    }

    // Widen a short baseline only locally. Use one-sided measurements at
    // the edges, never inferred entry or exit headings.
    private static func heading(at i: Int, in fixes: [Fix]) -> Double? {
        for radius in 1...3 {
            let a = fixes[max(0, i - radius)], b = fixes[min(fixes.count - 1, i + radius)]
            guard b.time - a.time <= 5 else { break }
            let vector = b.location - a.location
            let minimum = max(6, a.accuracy + b.accuracy)
            if length(vector) >= minimum, b.time - a.time >= 0.9 {
                // At a dense edge, temper the one-sided bearing with a
                // second observation so one displaced endpoint cannot
                // manufacture a large reversal along a straight track.
                if radius == 1, b.time - a.time < 1.5, i == 0 || i == fixes.count - 1 {
                    let c = fixes[max(0, i - 2)], d = fixes[min(fixes.count - 1, i + 2)]
                    let span = (d.location - c.location) * ((b.time - a.time) / (d.time - c.time))
                    let blended = vector * 0.6 + span * 0.4
                    return atan2(blended.y, blended.x)
                }
                return atan2(vector.y, vector.x)
            }
        }
        return nil
    }

    // Heading centres delimit disjoint sensor intervals. Check the rotation
    // along the arc as well as its sum: a single wrist flick can match a sum.
    private static func corroborated(
        _ points: ArraySlice<TrackPoint>, arc: ArraySlice<Fix>, angles: ArraySlice<Double>, direction: Double
    ) -> Bool {
        guard let entry = angles.first, let exit = angles.last else { return false }
        let degrees = direction * (exit - entry) * 180 / .pi
        var signed = 0.0, travel = 0.0, activeSeconds = 0.0
        var activeIntervals = 0
        for ((first, last), angle) in zip(zip(arc, arc.dropFirst()), angles.dropFirst()) {
            for i in (first.index + 1)...last.index {
                let b = points[i]
                let dt = b.timestamp.timeIntervalSince(points[i - 1].timestamp)
                guard !b.startsLeg, (0.3...2.1).contains(dt),
                      let yaw = b.motionYawDegrees, abs(Double(yaw)) <= 86 * dt + 0.5
                else { return false }
                let change = Double(yaw) * direction
                signed += change
                travel += abs(change)
                if change >= 3 * dt {
                    activeIntervals += 1
                    activeSeconds += dt
                }
            }
            let progress = direction * (angle - entry) * 180 / .pi
            guard abs(signed - progress) <= max(13, degrees * 0.3) else { return false }
        }
        return activeIntervals >= 2 && activeSeconds >= 1.5 && signed >= 27
            && signed >= travel * 0.8 && abs(signed - degrees) <= min(20, degrees * 0.35)
    }

    private enum Confirmation { case speed, motion }

    // A centred bearing and a smoothed chord both flatten fast S turns.
    // Check the original GPS edges of this same candidate before rejecting
    // it. Require two offsets, progressive rotation and plausible travel.
    private static func compactBow(
        _ arc: ArraySlice<Fix>, points: ArraySlice<TrackPoint>, direction: Double
    ) -> Confirmation? {
        guard let a = arc.first, let b = arc.last, b.time - a.time <= 7 else { return nil }
        let chord = b.raw - a.raw
        let distance = length(chord)
        guard distance >= 14 else { return nil }
        var previous = a
        var bearing: Double?
        var rotation = 0.0, reverse = 0.0
        var support = 0, weak = 0, steps = 0
        var travel = 0.0, measured = 0.0, uncertainty = 0.0
        var consistentSpeed = true
        var angles = [0.0]
        for fix in arc.dropFirst() {
            let edge = fix.raw - previous.raw
            let dt = fix.time - previous.time
            let step = length(edge)
            guard step >= 3, step >= 2.5 * dt, step <= 55 * dt else { return nil }
            let angle = atan2(edge.y, edge.x)
            if let bearing {
                let delta = angle - bearing
                let turn = direction * atan2(sin(delta), cos(delta)) * 180 / .pi
                guard abs(turn) < 85 else { return nil }
                angles.append(direction * (rotation + turn / 2) * .pi / 180)
                rotation += turn
                reverse += max(0, -turn)
                if turn >= 8 { steps += 1 }
            }
            // Thinning must not turn a single speed sample into coverage
            // of a longer interval with missing or contradictory readings.
            for i in (previous.index + 1)...fix.index {
                let point = points[i]
                guard let speed = point.speedMps, let error = point.speedAccuracyMps,
                      (0...1.5).contains(error), (3...55).contains(speed),
                      abs(step / dt - speed) <= max(2, 0.35 * speed) else {
                    consistentSpeed = false
                    break
                }
                let seconds = point.timestamp.timeIntervalSince(points[i - 1].timestamp)
                measured += speed * seconds
                uncertainty += error * seconds
            }
            travel += step
            let v = fix.raw - a.raw
            let height = direction * (v.x * chord.y - v.y * chord.x) / distance
            let accuracy = max(a.accuracy, b.accuracy, fix.accuracy)
            if height >= max(3, 0.8 * accuracy) { weak += 1 }
            if height >= max(5, 1.35 * accuracy) { support += 1 }
            bearing = angle
            previous = fix
        }
        guard steps >= 2, reverse <= 8, (35...150).contains(rotation) else { return nil }
        // Edge bearings are centred between fixes. Compare yaw against
        // their unwrapped midpoints, without the second smoothing pass.
        angles.append(direction * rotation * .pi / 180)
        if weak >= 2, corroborated(points, arc: arc, angles: angles[...], direction: direction) {
            return .motion
        }
        // On a noisy straight line raw GPS steps overstate travel. Require
        // independent speed coverage over the whole bow and enough extra
        // distance beyond its chord even after allowing for speed error.
        guard support >= 2, rotation >= 55, consistentSpeed,
              measured - distance > max(uncertainty, 0.06 * distance),
              abs(travel - measured) <= 0.12 * measured else { return nil }
        return .speed
    }

    private static func countTurns(
        _ headings: [Double], fixes: ArraySlice<Fix>, points: ArraySlice<TrackPoint>,
        covered: inout IndexSet, result: inout Estimate
    ) {
        let reversal = 20 * Double.pi / 180
        var start = 0
        var extreme = 0
        var direction = 0.0

        func finishArc() {
            let degrees = abs(headings[extreme] - headings[start]) * 180 / .pi
            let strong = degrees >= 45
            let arc = fixes[(fixes.startIndex + start)...(fixes.startIndex + extreme)]
            // The one-sided exit can repeat its neighbour's baseline.
            // Include that last speed/yaw interval only for corroboration.
            let sharedExit = extreme == headings.count - 2 && headings.last == headings[extreme]
            let compactArc = sharedExit ? fixes[arc.startIndex...] : arc
            let a = arc.first!, b = arc.last!
            let chord = b.location - a.location
            let distance = length(chord)
            guard arc.count >= 4, b.time - a.time >= 2.5, distance >= max(14, a.accuracy + b.accuracy),
                  degrees < 165 else {
                if strong { result.incomplete = true }
                return
            }
            // Require multiple measured offsets on the inside of the bow.
            // Smoothing alone must never spread one spike into two votes.
            func offset(_ location: Position) -> Double {
                let v = location - a.location
                return direction * (v.x * chord.y - v.y * chord.x) / distance
            }
            var strongest = 0.0, second = 0.0
            var weakerEvidence = 0, broadEvidence = 0
            var height = 0.0, previous = offset(a.raw), travel = 0.0
            for fix in arc.dropFirst().dropLast() {
                let raw = offset(fix.raw)
                travel += abs(raw - previous)
                previous = raw
                let bow = min(raw, offset(fix.location))
                let accuracy = max(fix.accuracy, (a.accuracy + b.accuracy) / 2)
                height = max(height, raw)
                if bow >= max(10, 2 * accuracy) { broadEvidence += 1 }
                if bow >= max(4, 1.35 * accuracy) {
                    let support = bow / max(1, accuracy)
                    second = max(second, min(support, strongest))
                    strongest = max(strongest, support)
                }
                if bow >= max(2.5, accuracy) { weakerEvidence += 1 }
            }
            // The raw track should approach and leave one apex. Repeated
            // sideways jumps can mimic a smooth turn after filtering.
            travel += abs(offset(b.raw) - previous)
            let coherent = travel <= 3 * height
            let broad = degrees >= 32 && broadEvidence >= 3
            let distinct = strong && second > 0 && (strongest + second) / 2 >= 1.7
            func accept(_ end: Fix) {
                covered.insert(integersIn: (a.index + 1)..<end.index)
                result.indices.append((a.index + end.index) / 2)
            }
            if coherent && (broad || distinct) {
                accept(b)
            } else if degrees >= 28 && coherent && weakerEvidence >= 2, corroborated(
                points, arc: arc, angles: headings[start...extreme], direction: direction
            ) {
                accept(b)
                result.motionAssisted = true
            } else if degrees >= 28 && coherent,
                      let confirmation = compactBow(compactArc, points: points, direction: direction) {
                accept(compactArc.last!)
                result.incomplete = true
                if confirmation == .motion { result.motionAssisted = true }
            } else if strong || (broadEvidence > 0 && second > 0 && (start == 0 || extreme == headings.count - 1)) {
                // A wide but clipped entry or exit is ambiguous.
                result.incomplete = true
            }
        }

        for i in headings.indices.dropFirst() {
            if direction == 0 {
                let delta = headings[i] - headings[start]
                guard abs(delta) >= reversal else { continue }
                direction = delta > 0 ? 1 : -1
                extreme = i
            } else {
                let delta = direction * (headings[i] - headings[extreme])
                if delta > 0 {
                    extreme = i
                } else if delta <= -reversal {
                    finishArc()
                    start = extreme
                    extreme = i
                    direction = -direction
                }
            }
        }
        if direction != 0 { finishArc() }
    }
}
