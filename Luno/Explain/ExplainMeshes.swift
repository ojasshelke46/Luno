//
//  ExplainMeshes.swift
//  Luno
//
//  Explain Mode (12L): the shapes SceneKit doesn't have. A lathe sweeps a
//  profile round the y axis (a partial sweep leaves a cut-open wedge facing
//  the camera, with flat cut faces), a tube follows a smooth spline, and a
//  blob melts spheres into one soft surface (naive surface nets over a
//  metaball field). Pure math, so it's tested without a GPU; the builder
//  turns a `Mesh` into an SCNGeometry.
//

import CoreGraphics
import Foundation
import simd

nonisolated struct ExplainMesh: Equatable, Sendable {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// Outer surface triangles.
    var indices: [UInt32] = []
    /// Cut faces (drawn with the hatched cut material), if any.
    var cutIndices: [UInt32] = []
    /// Texture coordinates (for hatching); empty: the builder makes planar ones.
    var uvs: [SIMD2<Float>] = []

    var triangleCount: Int { (indices.count + cutIndices.count) / 3 }

    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard let first = positions.first else { return (.zero, .zero) }
        return positions.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }
}

nonisolated enum ExplainMeshes {
    /// Where the open wedge of a partial lathe points: between +x and +z, towards the default camera.
    static let cutCentreDegrees: Double = 45

    // MARK: Lathe

    static func lathe(profile input: [CGPoint], sweepDegrees: Double) -> ExplainMesh {
        var profile = input.map { CGPoint(x: max(0, $0.x), y: $0.y) }
        guard profile.count >= 2 else { return ExplainMesh() }
        // A few profile points read as facets: run a smooth curve through them.
        if profile.count >= 3 {
            let smooth = InkTrail.smoothed(profile, times: profile.indices.map(Double.init), samplesPerSegment: 6)
            profile = smooth.points.map { CGPoint(x: max(0, $0.x), y: $0.y) }
        }
        // Close the ends onto the axis so the solid has a bottom and a top.
        if profile.first!.x > 0.001 { profile.insert(CGPoint(x: 0, y: profile.first!.y), at: 0) }
        if profile.last!.x > 0.001 { profile.append(CGPoint(x: 0, y: profile.last!.y)) }
        let sweep = min(max(sweepDegrees, 10), 360)
        let isFull = sweep >= 359.5
        let segments = max(12, Int((96 * sweep / 360).rounded()))
        let gap = 360 - sweep
        let startDegrees = isFull ? 0 : cutCentreDegrees + gap / 2
        let start = startDegrees * .pi / 180
        let span = sweep * .pi / 180

        // 2D normals of the profile (outwards when the profile runs bottom to top).
        let profileNormals: [CGPoint] = profile.indices.map { index in
            let before = profile[max(index - 1, 0)]
            let after = profile[min(index + 1, profile.count - 1)]
            let tangent = CGPoint(x: after.x - before.x, y: after.y - before.y)
            let length = max(hypot(tangent.x, tangent.y), 1e-6)
            return CGPoint(x: tangent.y / length, y: -tangent.x / length)
        }

        var mesh = ExplainMesh()
        let rings = segments + 1
        for segment in 0..<rings {
            let angle = start + span * Double(segment) / Double(segments)
            let cosine = Float(cos(angle)), sine = Float(sin(angle))
            for (point, normal) in zip(profile, profileNormals) {
                mesh.positions.append(SIMD3(Float(point.x) * cosine, Float(point.y), Float(point.x) * sine))
                mesh.normals.append(simd_normalize(SIMD3(Float(normal.x) * cosine, Float(normal.y), Float(normal.x) * sine) + 1e-9))
                mesh.uvs.append(SIMD2(Float(segment) / Float(segments) * 4, Float(point.y)))
            }
        }
        let count = profile.count
        for segment in 0..<segments {
            for index in 0..<(count - 1) {
                let a = UInt32(segment * count + index), b = UInt32(segment * count + index + 1)
                let c = UInt32((segment + 1) * count + index + 1), d = UInt32((segment + 1) * count + index)
                mesh.indices += [a, c, b, a, d, c]
            }
        }
        guard !isFull else { return mesh }
        // The two flat cut faces: strips between the axis and the profile.
        for (angle, facing) in [(start, Float(-1)), (start + span, Float(1))] {
            let cosine = Float(cos(angle)), sine = Float(sin(angle))
            let normal = SIMD3<Float>(-sine, 0, cosine) * facing
            let base = UInt32(mesh.positions.count)
            for point in profile {
                mesh.positions.append(SIMD3(0, Float(point.y), 0))
                mesh.normals.append(normal)
                mesh.uvs.append(SIMD2(0, Float(point.y)))
                mesh.positions.append(SIMD3(Float(point.x) * cosine, Float(point.y), Float(point.x) * sine))
                mesh.normals.append(normal)
                mesh.uvs.append(SIMD2(Float(point.x), Float(point.y)))
            }
            for index in 0..<(count - 1) {
                let axisLow = base + UInt32(index * 2), edgeLow = axisLow + 1
                let axisHigh = axisLow + 2, edgeHigh = axisLow + 3
                if facing > 0 { mesh.cutIndices += [axisLow, edgeLow, edgeHigh, axisLow, edgeHigh, axisHigh] }
                else { mesh.cutIndices += [axisLow, edgeHigh, edgeLow, axisLow, axisHigh, edgeHigh] }
            }
        }
        return mesh
    }

    // MARK: Tube

    static func catmullRom3(_ points: [SIMD3<Float>], samplesPerSegment: Int, closed: Bool) -> [SIMD3<Float>] {
        guard points.count >= 2 else { return points }
        let count = points.count
        func point(_ index: Int) -> SIMD3<Float> {
            closed ? points[(index % count + count) % count] : points[min(max(index, 0), count - 1)]
        }
        var curve: [SIMD3<Float>] = []
        let segments = closed ? count : count - 1
        for segment in 0..<segments {
            let p0 = point(segment - 1), p1 = point(segment), p2 = point(segment + 1), p3 = point(segment + 2)
            for step in 0..<samplesPerSegment {
                let t = Float(step) / Float(samplesPerSegment)
                let t2 = t * t, t3 = t2 * t
                let a: SIMD3<Float> = p1 * 2
                let b: SIMD3<Float> = (p2 - p0) * t
                var c: SIMD3<Float> = p0 * 2
                c -= p1 * 5
                c += p2 * 4
                c -= p3
                var d: SIMD3<Float> = p1 * 3
                d -= p0
                d -= p2 * 3
                d += p3
                let sum: SIMD3<Float> = a + b + c * t2 + d * t3
                curve.append(sum * 0.5)
            }
        }
        if !closed { curve.append(points[count - 1]) }
        return curve
    }

    static func tube(points input: [SIMD3<Float>], radius: Float, closed: Bool, sides: Int = 12) -> ExplainMesh {
        let path = catmullRom3(input, samplesPerSegment: 8, closed: closed)
        guard path.count >= 2 else { return ExplainMesh() }
        // Parallel-transport frames, so the tube doesn't twist.
        func tangent(_ index: Int) -> SIMD3<Float> {
            let before = path[max(index - 1, 0)], after = path[min(index + 1, path.count - 1)]
            let direction = after - before
            return simd_length(direction) > 1e-6 ? simd_normalize(direction) : SIMD3(1, 0, 0)
        }
        var normal: SIMD3<Float> = {
            let first = tangent(0)
            let helper: SIMD3<Float> = abs(first.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            return simd_normalize(simd_cross(first, helper))
        }()
        var mesh = ExplainMesh()
        var previousTangent = tangent(0)
        for index in path.indices {
            let currentTangent = tangent(index)
            let axis = simd_cross(previousTangent, currentTangent)
            if simd_length(axis) > 1e-6 {
                let angle = acos(min(max(simd_dot(previousTangent, currentTangent), -1), 1))
                normal = simd_act(simd_quatf(angle: angle, axis: simd_normalize(axis)), normal)
            }
            previousTangent = currentTangent
            let binormal = simd_normalize(simd_cross(currentTangent, normal))
            for side in 0..<sides {
                let angle = Float(side) / Float(sides) * 2 * .pi
                let offset = cos(angle) * normal + sin(angle) * binormal
                mesh.positions.append(path[index] + offset * radius)
                mesh.normals.append(offset)
            }
        }
        let rings = path.count
        for ring in 0..<(rings - 1) {
            for side in 0..<sides {
                let next = (side + 1) % sides
                let a = UInt32(ring * sides + side), b = UInt32(ring * sides + next)
                let c = UInt32((ring + 1) * sides + next), d = UInt32((ring + 1) * sides + side)
                mesh.indices += [a, b, c, a, c, d]
            }
        }
        if !closed {
            // Flat end caps.
            for (ring, facing) in [(0, Float(-1)), (rings - 1, Float(1))] {
                let centre = UInt32(mesh.positions.count)
                mesh.positions.append(path[ring])
                mesh.normals.append(tangent(ring) * facing)
                for side in 0..<sides {
                    let next = (side + 1) % sides
                    let a = UInt32(ring * sides + side), b = UInt32(ring * sides + next)
                    mesh.indices += facing > 0 ? [centre, a, b] : [centre, b, a]
                }
            }
        }
        return mesh
    }

    // MARK: Blob

    /// The metaball field: positive inside. Each sphere is (x, y, z, radius).
    static func field(_ point: SIMD3<Float>, spheres: [SIMD4<Float>]) -> Float {
        var total: Float = 0
        for sphere in spheres {
            let delta = point - SIMD3(sphere.x, sphere.y, sphere.z)
            total += sphere.w * sphere.w / max(simd_length_squared(delta), 1e-6)
        }
        return total - 1
    }

    static func gradient(_ point: SIMD3<Float>, spheres: [SIMD4<Float>]) -> SIMD3<Float> {
        var total = SIMD3<Float>.zero
        for sphere in spheres {
            let delta = point - SIMD3(sphere.x, sphere.y, sphere.z)
            let lengthSquared = max(simd_length_squared(delta), 1e-6)
            total += -2 * sphere.w * sphere.w * delta / (lengthSquared * lengthSquared)
        }
        return total
    }

    static func blob(spheres raw: [[Double]], resolution: Int = 36) -> ExplainMesh {
        let spheres = raw.filter { $0.count >= 4 }.map { SIMD4<Float>(Float($0[0]), Float($0[1]), Float($0[2]), Float(abs($0[3]))) }
        guard !spheres.isEmpty else { return ExplainMesh() }
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for sphere in spheres {
            let centre = SIMD3(sphere.x, sphere.y, sphere.z)
            // Neighbours add up, so the surface can sit a little outside each radius.
            low = simd_min(low, centre - sphere.w * 1.6)
            high = simd_max(high, centre + sphere.w * 1.6)
        }
        let extent = high - low
        let cell = max(extent.x, extent.y, extent.z) / Float(resolution)
        let size = SIMD3<Int>(Int((extent.x / cell).rounded(.up)) + 1, Int((extent.y / cell).rounded(.up)) + 1, Int((extent.z / cell).rounded(.up)) + 1)
        func gridIndex(_ x: Int, _ y: Int, _ z: Int) -> Int { (z * size.y + y) * size.x + x }
        func position(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> { low + SIMD3(Float(x), Float(y), Float(z)) * cell }
        var values = [Float](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z { for y in 0..<size.y { for x in 0..<size.x { values[gridIndex(x, y, z)] = field(position(x, y, z), spheres: spheres) } } }

        // One vertex per cell the surface crosses, at the mean of its edge crossings.
        let corners: [SIMD3<Int>] = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0], [0, 0, 1], [1, 0, 1], [0, 1, 1], [1, 1, 1]].map { SIMD3($0[0], $0[1], $0[2]) }
        let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        var cellVertex = [Int32](repeating: -1, count: size.x * size.y * size.z)
        var mesh = ExplainMesh()
        for z in 0..<(size.z - 1) {
            for y in 0..<(size.y - 1) {
                for x in 0..<(size.x - 1) {
                    var sum = SIMD3<Float>.zero
                    var crossings = 0
                    for (from, to) in edges {
                        let a = SIMD3(x, y, z) &+ corners[from], b = SIMD3(x, y, z) &+ corners[to]
                        let valueA = values[gridIndex(a.x, a.y, a.z)], valueB = values[gridIndex(b.x, b.y, b.z)]
                        guard (valueA > 0) != (valueB > 0) else { continue }
                        let fraction = valueA / (valueA - valueB)
                        sum += position(a.x, a.y, a.z) + (position(b.x, b.y, b.z) - position(a.x, a.y, a.z)) * fraction
                        crossings += 1
                    }
                    guard crossings > 0 else { continue }
                    let vertex = sum / Float(crossings)
                    cellVertex[gridIndex(x, y, z)] = Int32(mesh.positions.count)
                    mesh.positions.append(vertex)
                    let gradient = gradient(vertex, spheres: spheres)
                    mesh.normals.append(simd_length(gradient) > 1e-6 ? -simd_normalize(gradient) : SIMD3(0, 1, 0))
                }
            }
        }
        // A quad for every grid edge the surface crosses, joining the four cells around it.
        func quad(_ cells: [SIMD3<Int>], flip: Bool) {
            let vertices = cells.map { cellVertex[gridIndex($0.x, $0.y, $0.z)] }
            guard vertices.allSatisfy({ $0 >= 0 }) else { return }
            let v = vertices.map { UInt32($0) }
            mesh.indices += flip ? [v[0], v[2], v[1], v[0], v[3], v[2]] : [v[0], v[1], v[2], v[0], v[2], v[3]]
        }
        for z in 1..<(size.z - 1) {
            for y in 1..<(size.y - 1) {
                for x in 1..<(size.x - 1) {
                    let inside = values[gridIndex(x, y, z)] > 0
                    if x + 1 < size.x, inside != (values[gridIndex(x + 1, y, z)] > 0) {
                        quad([SIMD3(x, y - 1, z - 1), SIMD3(x, y, z - 1), SIMD3(x, y, z), SIMD3(x, y - 1, z)], flip: !inside)
                    }
                    if y + 1 < size.y, inside != (values[gridIndex(x, y + 1, z)] > 0) {
                        quad([SIMD3(x - 1, y, z - 1), SIMD3(x - 1, y, z), SIMD3(x, y, z), SIMD3(x, y, z - 1)], flip: !inside)
                    }
                    if z + 1 < size.z, inside != (values[gridIndex(x, y, z + 1)] > 0) {
                        quad([SIMD3(x - 1, y - 1, z), SIMD3(x, y - 1, z), SIMD3(x, y, z), SIMD3(x - 1, y, z)], flip: !inside)
                    }
                }
            }
        }
        return mesh
    }
}
