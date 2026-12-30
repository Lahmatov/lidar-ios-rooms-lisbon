import Foundation
import Testing
@testable import ScanSpaceKit

// Phase 7.1: which detail level a scene draws (`Scene3DRenderSettings.detailLevel`).

private func polishDetailSettings(simplified: Int, box: Int) -> Scene3DRenderSettings {
    Scene3DRenderSettings(
        antialiasing: .none,
        thumbnailAntialiasing: .none,
        shadows: .none,
        ambientOcclusionIntensity: 0,
        usesHDR: false,
        preferredFramesPerSecond: 30,
        chamferSegmentCount: 1,
        radialSegmentCount: 6,
        sphereSegmentCount: 4,
        simplifiedModelItemThreshold: simplified,
        boxModelItemThreshold: box
    )
}

@Suite("Parametric detail level")
struct PolishDetailLevelTests {
    @Test("Fast: full up to 24 items, low from 25 to 150, boxes from 151")
    func fastThresholds() {
        let fast = Scene3DRenderSettings.fast
        #expect(fast.simplifiedModelItemThreshold == 24)
        #expect(fast.boxModelItemThreshold == 150)
        #expect(fast.detailLevel(itemCount: 0) == .full)
        #expect(fast.detailLevel(itemCount: 24) == .full)
        #expect(fast.detailLevel(itemCount: 25) == .low)
        #expect(fast.detailLevel(itemCount: 150) == .low)
        #expect(fast.detailLevel(itemCount: 151) == .box)
    }

    @Test("Nice: full up to 60 items, low from 61 to 300, boxes from 301")
    func niceThresholds() {
        let nice = Scene3DRenderSettings.nice
        #expect(nice.simplifiedModelItemThreshold == 60)
        #expect(nice.boxModelItemThreshold == 300)
        #expect(nice.detailLevel(itemCount: 60) == .full)
        #expect(nice.detailLevel(itemCount: 61) == .low)
        #expect(nice.detailLevel(itemCount: 300) == .low)
        #expect(nice.detailLevel(itemCount: 301) == .box)
    }

    @Test("negative and huge item counts give full and box")
    func extremeCounts() {
        for settings in [Scene3DRenderSettings.fast, .nice] {
            #expect(settings.detailLevel(itemCount: -10) == .full)
            #expect(settings.detailLevel(itemCount: Int.max) == .box)
        }
    }

    @Test("usesSimplifiedModels agrees with the detail level", arguments: [0, 24, 25, 60, 61, 150, 151, 300, 301])
    func simplifiedMatchesLevel(itemCount: Int) {
        for settings in [Scene3DRenderSettings.fast, .nice] {
            let level = settings.detailLevel(itemCount: itemCount)
            let isSimplified = level != .full
            #expect(settings.usesSimplifiedModels(itemCount: itemCount) == isSimplified)
        }
    }

    @Test("the box threshold is never below the simplified threshold")
    func boxThresholdNeverBelowSimplified() {
        let lowered = polishDetailSettings(simplified: 40, box: 10)
        #expect(lowered.boxModelItemThreshold == 40)
        #expect(lowered.detailLevel(itemCount: 40) == .full)
        #expect(lowered.detailLevel(itemCount: 41) == .box)
        for settings in [Scene3DRenderSettings.fast, .nice] {
            #expect(settings.boxModelItemThreshold >= settings.simplifiedModelItemThreshold)
        }
    }

    @Test("the box threshold defaults to 150 for older initialiser calls")
    func boxThresholdDefault() {
        let settings = Scene3DRenderSettings(
            antialiasing: .none,
            thumbnailAntialiasing: .none,
            shadows: .none,
            ambientOcclusionIntensity: 0,
            usesHDR: false,
            preferredFramesPerSecond: 60,
            chamferSegmentCount: 1,
            radialSegmentCount: 12,
            sphereSegmentCount: 10,
            simplifiedModelItemThreshold: 24
        )
        #expect(settings.boxModelItemThreshold == Scene3DRenderSettings.defaultBoxModelItemThreshold)
        #expect(Scene3DRenderSettings.defaultBoxModelItemThreshold == 150)
    }

    @Test("full detail keeps the quality's segment counts", arguments: GraphicsQuality.allCases)
    func fullSegments(quality: GraphicsQuality) {
        let settings = Scene3DRenderSettings.settings(for: quality)
        #expect(settings.radialSegmentCount(for: .full) == settings.radialSegmentCount)
        #expect(settings.sphereSegmentCount(for: .full) == settings.sphereSegmentCount)
    }

    @Test("low detail and boxes use the coarse segment counts", arguments: GraphicsQuality.allCases)
    func lowSegments(quality: GraphicsQuality) {
        let settings = Scene3DRenderSettings.settings(for: quality)
        for level in [ParametricDetailLevel.low, .box] {
            #expect(settings.radialSegmentCount(for: level) == Scene3DRenderSettings.lowDetailRadialSegmentCount)
            #expect(settings.sphereSegmentCount(for: level) == Scene3DRenderSettings.lowDetailSphereSegmentCount)
            #expect(settings.radialSegmentCount(for: level) <= settings.radialSegmentCount)
            #expect(settings.sphereSegmentCount(for: level) <= settings.sphereSegmentCount)
        }
    }

    @Test("coarse segment counts never exceed a quality's own")
    func coarseNeverAboveQuality() {
        let cheap = polishDetailSettings(simplified: 10, box: 20)
        #expect(cheap.radialSegmentCount(for: .low) == 6)
        #expect(cheap.sphereSegmentCount(for: .low) == 4)
    }

    @Test("the low-detail constants")
    func lowDetailConstants() {
        #expect(Scene3DRenderSettings.lowDetailRadialSegmentCount == 8)
        #expect(Scene3DRenderSettings.lowDetailSphereSegmentCount == 6)
        #expect(Scene3DRenderSettings.lowDetailMaximumPartCount == 14)
        let fraction: Double = Scene3DRenderSettings.lowDetailMinimumVolumeFraction
        #expect(fraction == 0.001)
        #expect(ParametricDetailLevel.allCases == [.full, .low, .box])
    }
}
