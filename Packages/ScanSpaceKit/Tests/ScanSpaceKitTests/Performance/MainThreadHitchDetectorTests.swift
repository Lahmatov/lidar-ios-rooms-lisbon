import Testing
@testable import ScanSpaceKit

@Suite("MainThreadHitchDetector")
struct MainThreadHitchDetectorTests {
    /// Interval and threshold are binary fractions, so the arithmetic below is exact.
    private func makeDetector() -> MainThreadHitchDetector {
        MainThreadHitchDetector(pingInterval: 0.25, threshold: 0.125)
    }

    @Test func firstPingReportsNothing() {
        var detector = makeDetector()
        let hitch = detector.ping(at: 100)
        #expect(hitch == nil)
    }

    @Test func onTimePingsReportNothing() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        let second = detector.ping(at: 100.25)
        let third = detector.ping(at: 100.5)
        #expect(second == nil)
        #expect(third == nil)
    }

    @Test func slightlyLatePingStaysBelowThreshold() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        let hitch = detector.ping(at: 100.25 + 0.0625)
        #expect(hitch == nil)
    }

    @Test func latePingReportsGapMinusInterval() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        let hitch = detector.ping(at: 101)
        #expect(hitch == PerformanceHitch(durationSeconds: 0.75, endUptime: 101))
    }

    @Test func thresholdItselfCountsAsAHitch() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        let hitch = detector.ping(at: 100.375)
        #expect(hitch?.durationSeconds == 0.125)
    }

    @Test func backwardsClockReportsNothingAndRestartsFromThere() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        let backwards = detector.ping(at: 90)
        let next = detector.ping(at: 90.25)
        let late = detector.ping(at: 92)
        #expect(backwards == nil)
        #expect(next == nil)
        #expect(late?.durationSeconds == 1.5)
    }

    @Test func gapsOverThirtySecondsAreSuspendsNotHitches() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        let suspended = detector.ping(at: 131)
        #expect(suspended == nil)
        let edge = detector.ping(at: 161)
        #expect(edge?.durationSeconds == 29.75)
    }

    @Test func resetForgetsThePreviousPing() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        detector.reset()
        let afterPause = detector.ping(at: 105)
        #expect(afterPause == nil)
    }

    @Test func invalidConfigurationFallsBackToSafeValues() {
        let nan = MainThreadHitchDetector(pingInterval: .nan, threshold: .infinity)
        #expect(nan.pingInterval == MainThreadHitchDetector.defaultPingInterval)
        #expect(nan.threshold == MainThreadHitchDetector.defaultThreshold)
        let negative = MainThreadHitchDetector(pingInterval: -1, threshold: 0)
        #expect(negative.pingInterval == 0.001)
        #expect(negative.threshold == 0.001)
        let defaults = MainThreadHitchDetector()
        #expect(defaults.pingInterval == 0.05)
        #expect(defaults.threshold == 0.1)
    }

    @Test func nonFiniteTimestampsReportNothing() {
        var detector = makeDetector()
        _ = detector.ping(at: 100)
        let infinite = detector.ping(at: .infinity)
        #expect(infinite == nil)
    }
}

@Suite("FrameRateWindow")
struct FrameRateWindowTests {
    @Test func sixtyFramesInOneSecondGiveSixty() {
        var window = FrameRateWindow()
        var results: [Double] = []
        for index in 0...60 {
            if let value = window.frame(at: Double(index) / 60) { results.append(value) }
        }
        #expect(results.count == 1)
        #expect(abs((results.first ?? 0) - 60) < 1e-9)
    }

    @Test func noValueBeforeTheWindowEnds() {
        var window = FrameRateWindow(windowSeconds: 1)
        var any = false
        for index in 0..<60 {
            if window.frame(at: Double(index) / 60) != nil { any = true }
        }
        #expect(!any)
    }

    @Test func slowFramesGiveALowRate() {
        var window = FrameRateWindow(windowSeconds: 1)
        var results: [Double] = []
        for index in 0...30 {
            if let value = window.frame(at: Double(index) / 30) { results.append(value) }
        }
        #expect(abs((results.first ?? 0) - 30) < 1e-9)
    }

    @Test func eachWindowReportsOnItsOwn() {
        var window = FrameRateWindow(windowSeconds: 0.5)
        var results: [Double] = []
        for index in 0...120 {
            if let value = window.frame(at: Double(index) / 60) { results.append(value) }
        }
        #expect(results.count == 4)
        for value in results { #expect(abs(value - 60) < 1e-9) }
    }

    @Test func resetStartsANewWindowWithTheNextFrame() {
        var window = FrameRateWindow(windowSeconds: 1)
        _ = window.frame(at: 0)
        _ = window.frame(at: 0.5)
        window.reset()
        let restarted = window.frame(at: 10)
        let early = window.frame(at: 10.5)
        let full = window.frame(at: 11)
        #expect(restarted == nil)
        #expect(early == nil)
        #expect(abs((full ?? 0) - 2) < 1e-9)
    }

    @Test func timestampGoingBackwardsRestartsTheWindow() {
        var window = FrameRateWindow(windowSeconds: 1)
        _ = window.frame(at: 10)
        let backwards = window.frame(at: 9)
        let full = window.frame(at: 10)
        #expect(backwards == nil)
        #expect(abs((full ?? 0) - 1) < 1e-9)
    }

    @Test func windowLengthIsClamped() {
        #expect(FrameRateWindow(windowSeconds: 0).windowSeconds == 0.1)
        #expect(FrameRateWindow(windowSeconds: .nan).windowSeconds == FrameRateWindow.defaultWindowSeconds)
        #expect(FrameRateWindow().windowSeconds == 1)
    }
}
