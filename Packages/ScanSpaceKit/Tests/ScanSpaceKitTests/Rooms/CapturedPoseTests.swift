import Foundation
import Testing
import simd
@testable import ScanSpaceKit

@Suite("CapturedPose")
struct CapturedPoseTests {
    @Test("position and yaw survive a round trip", arguments: [Float(0), 0.5, -0.5, 1.5, -2.0, 3.0])
    func roundTrip(yaw: Float) {
        let position = SIMD3<Float>(1, 2, 3)

        let matrix = CapturedPose.matrix(position: position, yaw: yaw)

        #expect(CapturedPose.position(of: matrix) == position)
        #expect(abs(CapturedPose.yaw(of: matrix) - yaw) < 1e-5)
    }

    @Test("a yaw of pi comes back as plus or minus pi")
    func yawOfPi() {
        let matrix = CapturedPose.matrix(position: .zero, yaw: .pi)

        let magnitude: Float = abs(CapturedPose.yaw(of: matrix))

        #expect(abs(magnitude - Float.pi) < 1e-5)
    }

    @Test("the default yaw is 0")
    func defaultYaw() {
        let matrix = CapturedPose.matrix(position: SIMD3<Float>(0, 1, 0))

        #expect(CapturedPose.yaw(of: matrix) == 0)
    }

    @Test("local X axis for a yaw of 90 degrees points to -Z")
    func xAxisAtNinetyDegrees() {
        let matrix = CapturedPose.matrix(position: .zero, yaw: .pi / 2)
        let xAxis = matrix.columns.0

        #expect(abs(xAxis.x) < 1e-6)
        #expect(xAxis.y == 0)
        #expect(abs(xAxis.z + 1) < 1e-6)
    }

    @Test("a vertical X axis gives yaw 0")
    func verticalXAxis() {
        var matrix = matrix_identity_float4x4
        matrix.columns.0 = SIMD4<Float>(0, 1, 0, 0)

        #expect(CapturedPose.yaw(of: matrix) == 0)
    }
}
