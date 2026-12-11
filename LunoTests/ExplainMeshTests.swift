//
//  ExplainMeshTests.swift
//  LunoTests
//
//  Explain Mode (12L): the generated meshes are well formed (indices in
//  range, unit normals, cut faces only on partial sweeps) and the label
//  solver never overlaps labels or leaves the window, whatever the input.
//

import CoreGraphics
import Foundation
import simd
import Testing
@testable import Luno

struct ExplainMeshTests {
    private func assertWellFormed(_ mesh: ExplainMesh) {
        #expect(!mesh.positions.isEmpty)
        #expect(mesh.positions.count == mesh.normals.count)
        let vertexCount = UInt32(mesh.positions.count)
        #expect((mesh.indices + mesh.cutIndices).allSatisfy { $0 < vertexCount })
        #expect(mesh.indices.count % 3 == 0 && mesh.cutIndices.count % 3 == 0)
        #expect(mesh.normals.allSatisfy { abs(simd_length($0) - 1) < 0.01 || simd_length($0) == 0 })
        #expect(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        if !mesh.uvs.isEmpty { #expect(mesh.uvs.count == mesh.positions.count) }
    }

    @Test func fullLatheHasNoCutFaces() {
        let mesh = ExplainMeshes.lathe(profile: [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)], sweepDegrees: 360)
        assertWellFormed(mesh)
        #expect(mesh.cutIndices.isEmpty)
    }

    @Test func partialLatheHasCutFacesFacingTheCamera() {
        let mesh = ExplainMeshes.lathe(profile: [CGPoint(x: 0.2, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 0.4, y: 1)], sweepDegrees: 270)
        assertWellFormed(mesh)
        #expect(!mesh.cutIndices.isEmpty)
        // No outer surface inside the open wedge centred at +45° (between +x and +z).
        let wedgeDirection = simd_normalize(SIMD2<Float>(1, 1))
        let insideWedge = mesh.positions.filter { position in
            let horizontal = SIMD2<Float>(position.x, position.z)
            guard simd_length(horizontal) > 0.3 else { return false }
            return simd_dot(simd_normalize(horizontal), wedgeDirection) > 0.95
        }
        #expect(insideWedge.isEmpty)
    }

    @Test func degenerateProfilesGiveAnEmptyMesh() {
        #expect(ExplainMeshes.lathe(profile: [CGPoint(x: 1, y: 0)], sweepDegrees: 360).positions.isEmpty)
    }

    @Test func tubeFollowsItsPath() {
        let path: [SIMD3<Float>] = [[0, 0, 0], [1, 0.5, 0], [2, 0, 1], [3, 1, 1]]
        let mesh = ExplainMeshes.tube(points: path, radius: 0.1, closed: false)
        assertWellFormed(mesh)
        let bounds = mesh.bounds
        #expect(bounds.min.x < 0.05 && bounds.max.x > 2.95)
    }

    @Test func blobMeltsSpheresIntoOneSurface() {
        let mesh = ExplainMeshes.blob(spheres: [[0, 0, 0, 0.6], [0.7, 0.1, 0, 0.5], [-0.5, 0.4, 0.2, 0.4]], resolution: 24)
        assertWellFormed(mesh)
        #expect(mesh.triangleCount > 100)
        #expect(mesh.bounds.max.x > 0.9)
    }

    @Test(arguments: 0..<25)
    func labelsNeverOverlapOrLeaveTheWindow(seed: Int) {
        var generator = MeshSeededGenerator(seed: UInt64(seed) &+ 11)
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 420)
        let count = 1 + Int(generator.next() % 9)
        let inputs = (0..<count).map { index in
            LabelLayout.Input(
                id: "label\(index)",
                anchor: CGPoint(x: 160 + Double(generator.next() % 320), y: 80 + Double(generator.next() % 260)),
                size: CGSize(width: 40 + Double(generator.next() % 110), height: 22)
            )
        }
        let placed = LabelLayout.solve(inputs, centre: CGPoint(x: 320, y: 210), bounds: bounds)
        #expect(placed.count == inputs.count)
        #expect(!LabelLayout.overlaps(placed))
        #expect(placed.allSatisfy { bounds.contains($0.frame) })
    }
}

private struct MeshSeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
}
