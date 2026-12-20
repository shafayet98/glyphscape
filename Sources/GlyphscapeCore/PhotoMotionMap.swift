import Foundation

/// Rasterize in source coordinates once so every display crop stays registered.
struct PhotoMotionMap: Sendable {
    struct Zone: Sendable {
        let effect: PhotoMotion.Effect
        let dx, dy, rate, intensity, front, length: Float
    }
    private let zones: [Zone]
    private let labels: [UInt8]
    private let beachPosition: [Float]
    private let distance: [UInt8]
    private let width: Int
    private let scale: Float

    init(plan: PhotoMotion, width: Int, height: Int) throws {
        try plan.validate()
        self.width = width
        scale = Float(max(width, height)) / 720
        let unit = scale
        zones = plan.regions.map { region in
            let angle = Float(region.degrees) * .pi / 180
            let dx = cos(angle), dy = sin(angle)
            let projections = region.points.map { point in
                (Float(point.x * width) * dx + Float(point.y * height) * dy) / (1000 * unit)
            }
            let front = projections.max() ?? 0
            let length = max(1, front - (projections.min() ?? 0))
            return Zone(effect: region.effect, dx: dx, dy: dy,
                        rate: 0.25 + Float(region.speed) * 0.015, intensity: Float(region.strength) / 100,
                        front: front, length: length)
        }
        var ids = [UInt8](repeating: 0, count: width * height)
        for (index, region) in plan.regions.enumerated() {
            let points = region.points
            for row in 0..<height {
                let y = (Float(row) + 0.5) * 1000 / Float(height)
                var crossings = [Int]()
                var a = points[points.count - 1]
                for b in points {
                    if (Float(a.y) > y) != (Float(b.y) > y) {
                        let fraction = (y - Float(a.y)) / Float(b.y - a.y)
                        let x = Float(a.x) + fraction * Float(b.x - a.x)
                        crossings.append(Int((x * Float(width) / 1000).rounded()))
                    }
                    a = b
                }
                crossings.sort()
                for i in stride(from: 1, to: crossings.count, by: 2) {
                    for col in crossings[i - 1]..<crossings[i] {
                        ids[row * width + col] = UInt8(index + 1)
                    }
                }
            }
        }
        guard ids.contains(where: { $0 != 0 }) else { throw MotionError.noSubject }
        labels = ids

        // Intersect a line through each surf pixel with the two banks of its
        // polygon. The advancing foam follows bends and changes in beach width.
        var beach = [Float]()
        if zones.contains(where: { $0.effect == .surf }) {
            beach = Array(repeating: 0, count: ids.count)
            let outlines = plan.regions.map { region in
                region.points.map { SIMD2(Float($0.x * width), Float($0.y * height)) / 1000 }
            }
            for i in ids.indices where ids[i] != 0 {
                let id = Int(ids[i]) - 1
                let zone = zones[id]
                guard zone.effect == .surf else { continue }
                let origin = SIMD2(Float(i % width) + 0.5, Float(i / width) + 0.5)
                let outline = outlines[id]
                var a = outline[outline.count - 1] - origin
                var sea = -Float.infinity
                var land = Float.infinity
                for point in outline {
                    let b = point - origin
                    let edge = b - a
                    let determinant = zone.dx * edge.y - zone.dy * edge.x
                    if abs(determinant) > 0.0001 {
                        let u = (a.x * zone.dy - a.y * zone.dx) / determinant
                        if u >= 0 && u <= 1 {
                            let d = (a.x * edge.y - a.y * edge.x) / determinant
                            if d >= 0 { land = min(land, d) }
                            else { sea = max(sea, d) }
                        }
                    }
                    a = b
                }
                if land.isFinite && sea.isFinite { beach[i] = -sea / (land - sea) }
            }
        }
        beachPosition = beach

        // Feather inward only. Never displace the surrounding background.
        var edges = [UInt8](repeating: 64, count: ids.count)
        for i in ids.indices where ids[i] != 0 {
            if i % width > 0 { edges[i] = ids[i] == ids[i-1] ? min(edges[i], edges[i-1]+1) : 1 }
            if i >= width { edges[i] = ids[i] == ids[i-width] ? min(edges[i], edges[i-width]+1) : 1 }
        }
        for i in ids.indices.reversed() where ids[i] != 0 {
            if i % width < width-1 { edges[i] = ids[i] == ids[i+1] ? min(edges[i], edges[i+1]+1) : 1 }
            if i + width < ids.count { edges[i] = ids[i] == ids[i+width] ? min(edges[i], edges[i+width]+1) : 1 }
        }
        distance = edges
    }

    func pixel(in art: Artwork, x: Float, y: Float, time: Float) -> SIMD4<Float> {
        let index = Int(y) * width + Int(x)
        let id = Int(labels[index])
        guard id > 0 else { return art.sample(x: x, y: y) }
        let zone = zones[id - 1]
        let t = time * zone.rate
        let gain = zone.intensity * min(1, Float(distance[index]) / (8 * scale))
        let along = (x * zone.dx + y * zone.dy) / scale
        let across = (y * zone.dx - x * zone.dy) / scale
        var travel: Float = 0
        var lateral: Float = 0
        var light: Float = 1
        var foam: Float = 0
        switch zone.effect {
        case .glide, .undulate:
            // Track the subject in frame. Keep the head and any rider together.
            // The transverse wave travels from the shoulders toward the tail.
            let progress = min(1, max(0, (zone.front - along) / zone.length))
            let tail = max(0, (progress - 0.32) / 0.68)
            let beat = time * (0.85 + zone.rate * 0.86)
            let wave = zone.effect == .undulate ? tail * sin(beat * 1.65 - tail * 7) : 0
            let advance = 6 * sin(beat * 0.61) + 2 * sin(beat * 1.17)
            let lift = 9 * sin(beat) + 13 * wave
            let amplitude = (0.42 + 0.58 * zone.intensity) * min(1, zone.length / 180)
            // Bound motion at the outer edge so the silhouette cannot tear away.
            let amount = min(amplitude * scale, Float(distance[index]) / 32)
            let offsetX = (advance * zone.dx - lift * zone.dy) * amount
            let offsetY = (advance * zone.dy + lift * zone.dx) * amount
            return art.sample(x: x - offsetX, y: y - offsetY)
        case .water, .surf:
            let bend = sin(across * 0.053 + t * 0.7) + 0.6 * sin(across * 0.127 - t)
            let phase = along * 0.16 - t * 1.85 + bend
            let ripple = sin(phase) + 0.48 * sin(phase * 1.8 + across * 0.21 + t)
            travel = 3 * ripple
            light += gain * 0.26 * ripple
            if zone.effect == .surf {
                let surge = sin(t * 1.05 + bend * 0.3)
                let shoreline = 0.54 + 0.27 * surge + 0.085 * bend
                let depth = shoreline - beachPosition[index]
                let wet = min(1, max(0, 1 + depth * 14))
                travel = (travel + 9 * surge) * wet
                light = 1 + (light - 1) * wet
                let crest = max(0, 1 - abs(depth) * 6)
                let bubbles = 0.72 + 0.28 * sin(across * 0.85 + ripple * 4 + t)
                let wash = max(0, cos(phase)) * 0.36 * wet
                foam = min(1, gain * 1.8 * bubbles * (crest * crest + wash))
            }
        case .foliage, .petals:
            let gust = sin(1.35 * t - along * 0.02) + 0.36 * sin(t * 2.4 + across * 0.05)
            travel = 5 * gust
            lateral = (zone.effect == .petals ? 3 : 1) * sin(3 * t + along * 0.09)
            light += gain * gust * 0.14
        case .fire:
            let flame = sin(along * 0.14 - 6 * t + sin(across * 0.2 + t * 3))
            travel = 4 + 3 * flame
            lateral = 2.6 * sin(4 * t + along * 0.11)
            light += gain * (0.44 * flame + 0.21 * sin(11 * t))
        case .clouds:
            // Crossfade two advecting samples as each resets out of view.
            let cycle = time * (0.055 + zone.rate * 0.055)
            let u = cycle - floor(cycle)
            let v = u < 0.5 ? u + 0.5 : u - 0.5
            func drift(_ phase: Float) -> SIMD4<Float> {
                let speed = 0.45 + 0.55 * zone.intensity
                let shift = (phase - 0.5) * min(100 * speed * scale, Float(distance[index]) * 1.6)
                return art.sample(x: x - zone.dx * shift, y: y - zone.dy * shift)
            }
            let blend = 0.5 - 0.5 * cos(2 * Float.pi * u)
            return drift(u) * blend + drift(v) * (1 - blend)
        case .glow:
            light += gain * (0.34 * sin(t * 1.7) + 0.16 * sin(t * 2.83))
        }
        let dx = (travel * zone.dx - lateral * zone.dy) * gain * scale
        let dy = (travel * zone.dy + lateral * zone.dx) * gain * scale
        let pixel = art.sample(x: x - dx, y: y - dy) * light
        return pixel + (SIMD4<Float>(repeating: 1) - pixel) * foam
    }
}

private enum MotionError: LocalizedError {
    case noSubject
    var errorDescription: String? { "No moving subject found · Try ambient motion" }
}
