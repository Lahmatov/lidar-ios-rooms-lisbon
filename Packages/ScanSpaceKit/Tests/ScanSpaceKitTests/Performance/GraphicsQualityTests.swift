import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("GraphicsQuality")
struct GraphicsQualityTests {
    private struct Wrapper: Codable, Equatable {
        var quality: GraphicsQuality
    }

    @Test func rawValuesAndDefaultOrder() {
        #expect(GraphicsQuality.fast.rawValue == "fast")
        #expect(GraphicsQuality.nice.rawValue == "nice")
        #expect(GraphicsQuality.allCases == [.fast, .nice])
        #expect(GraphicsQuality.fast.id == "fast")
    }

    @Test func displayNamesAndSummariesAreFilledIn() {
        for quality in GraphicsQuality.allCases {
            #expect(!quality.displayName.isEmpty)
            #expect(!quality.summary.isEmpty)
        }
        #expect(GraphicsQuality.fast.displayName == "Fast")
        #expect(GraphicsQuality.nice.displayName == "Nice")
    }

    @Test func codableRoundTrip() throws {
        for quality in GraphicsQuality.allCases {
            let data = try JSONEncoder().encode(Wrapper(quality: quality))
            let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
            #expect(decoded.quality == quality)
        }
        let json = Data(#"{"quality":"nice"}"#.utf8)
        #expect(try JSONDecoder().decode(Wrapper.self, from: json).quality == .nice)
    }

    @Test func unknownRawValueFailsToDecode() {
        let json = Data(#"{"quality":"ultra"}"#.utf8)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(Wrapper.self, from: json)
        }
    }
}

@Suite("Scene3DRenderSettings")
struct Scene3DRenderSettingsTests {
    @Test func settingsForQualityMapsToThePresets() {
        #expect(Scene3DRenderSettings.settings(for: .fast) == .fast)
        #expect(Scene3DRenderSettings.settings(for: .nice) == .nice)
    }

    @Test func fastIsCheap() {
        let fast = Scene3DRenderSettings.fast
        #expect(fast.antialiasing == .multisampling2X)
        #expect(fast.shadows == .hard(mapSide: 1024))
        #expect(fast.ambientOcclusionIntensity == 0)
        #expect(!fast.usesAmbientOcclusion)
        #expect(!fast.usesHDR)
        #expect(fast.preferredFramesPerSecond == 60)
    }

    @Test func niceSpendsMore() {
        let nice = Scene3DRenderSettings.nice
        #expect(nice.antialiasing == .multisampling4X)
        if case .soft = nice.shadows {} else { Issue.record("nice must use soft shadows, got \(nice.shadows)") }
        #expect(nice.usesAmbientOcclusion)
        #expect(!nice.usesHDR)
        #expect(nice.preferredFramesPerSecond == 60)
    }

    @Test func fastUsesFewerSegmentsThanNice() {
        let fast = Scene3DRenderSettings.fast
        let nice = Scene3DRenderSettings.nice
        #expect(fast.chamferSegmentCount < nice.chamferSegmentCount)
        #expect(fast.radialSegmentCount < nice.radialSegmentCount)
        #expect(fast.sphereSegmentCount < nice.sphereSegmentCount)
        #expect(fast.simplifiedModelItemThreshold < nice.simplifiedModelItemThreshold)
        #expect(fast.boxModelItemThreshold < nice.boxModelItemThreshold)
        #expect(fast.chamferSegmentCount >= 1)
    }

    @Test func simplifiedModelsStartAboveTheThreshold() {
        for settings in [Scene3DRenderSettings.fast, .nice] {
            let threshold = settings.simplifiedModelItemThreshold
            #expect(!settings.usesSimplifiedModels(itemCount: 0))
            #expect(!settings.usesSimplifiedModels(itemCount: -5))
            #expect(!settings.usesSimplifiedModels(itemCount: threshold))
            #expect(settings.usesSimplifiedModels(itemCount: threshold + 1))
        }
    }
}
