import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PixelAlignment")
struct PixelAlignmentTests {
    private func close(_ first: Double, _ second: Double) -> Bool {
        abs(first - second) < 1e-12
    }

    @Test func snapRoundsToTheNearestDevicePixel() {
        #expect(PixelAlignment.snap(0.4, scale: 1) == 0)
        #expect(PixelAlignment.snap(0.6, scale: 1) == 1)
        #expect(PixelAlignment.snap(1.26, scale: 2) == 1.5)
        #expect(PixelAlignment.snap(1.24, scale: 2) == 1)
        #expect(close(PixelAlignment.snap(0.3, scale: 3), 1.0 / 3))
        #expect(PixelAlignment.snap(-1.4, scale: 1) == -1)
    }

    @Test func snapUpNeverShrinks() {
        #expect(PixelAlignment.snapUp(1.01, scale: 2) == 1.5)
        #expect(PixelAlignment.snapUp(1.0, scale: 2) == 1)
        #expect(PixelAlignment.snapUp(0.01, scale: 1) == 1)
        #expect(close(PixelAlignment.snapUp(0.34, scale: 3), 2.0 / 3))
    }

    @Test func hairlineIsOneDevicePixel() {
        #expect(PixelAlignment.hairline(scale: 1) == 1)
        #expect(PixelAlignment.hairline(scale: 2) == 0.5)
        #expect(close(PixelAlignment.hairline(scale: 3), 1.0 / 3))
    }

    @Test func lineWidthIsAWholeNumberOfPixelsAndAtLeastOne() {
        #expect(close(PixelAlignment.lineWidth(points: 1, scale: 3), 1.0 / 3 * 3))
        #expect(PixelAlignment.lineWidth(points: 1, scale: 2) == 1)
        #expect(PixelAlignment.lineWidth(points: 0.2, scale: 2) == 0.5)
        #expect(PixelAlignment.lineWidth(points: 1.5, scale: 2) == 1.5)
        #expect(PixelAlignment.lineWidth(points: 0, scale: 1) == 1)
        #expect(PixelAlignment.lineWidth(points: -4, scale: 2) == 0.5)
        #expect(PixelAlignment.lineWidth(points: .nan, scale: 2) == 0.5)
        #expect(PixelAlignment.lineWidth(scale: 2) == 1)
    }

    @Test func lineWidthOfOnePointAtScaleThreeIsThreePixels() {
        // 1 pt at 3x is 3 device pixels, expressed in points that is 1.
        let width = PixelAlignment.lineWidth(points: 1, scale: 3)
        #expect(close(width * 3, 3))
    }

    @Test(arguments: [0.0, -2.0, Double.nan, Double.infinity])
    func invalidScalesCountAsOne(scale: Double) {
        #expect(PixelAlignment.snap(1.4, scale: scale) == 1)
        #expect(PixelAlignment.snapUp(1.1, scale: scale) == 2)
        #expect(PixelAlignment.hairline(scale: scale) == 1)
        #expect(PixelAlignment.lineWidth(points: 1, scale: scale) == 1)
    }

    @Test func nonFiniteValuesSnapToZero() {
        #expect(PixelAlignment.snap(.nan, scale: 2) == 0)
        #expect(PixelAlignment.snap(.infinity, scale: 2) == 0)
        #expect(PixelAlignment.snapUp(.nan, scale: 2) == 0)
    }
}

@Suite("RetroClockFormat")
struct RetroClockFormatTests {
    /// 2024-01-15 14:05:30 UTC.
    private let date = Date(timeIntervalSince1970: 1_705_327_530)
    private let utc = TimeZone(identifier: "UTC") ?? .gmt

    /// Newer ICU versions put a narrow no-break space before AM / PM.
    private func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    @Test func twelveHourLocale() {
        let text = RetroClockFormat.string(for: date, timeZone: utc, locale: Locale(identifier: "en_US"))
        #expect(plain(text) == "2:05 PM")
    }

    @Test func twentyFourHourLocale() {
        let text = RetroClockFormat.string(for: date, timeZone: utc, locale: Locale(identifier: "de_DE"))
        #expect(plain(text) == "14:05")
    }

    @Test func usesTheGivenTimeZone() throws {
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let text = RetroClockFormat.string(for: date, timeZone: tokyo, locale: Locale(identifier: "de_DE"))
        #expect(plain(text) == "23:05")
    }

    @Test func midnightInTwelveHourFormat() {
        let midnight = Date(timeIntervalSince1970: 1_705_276_800) // 2024-01-15 00:00 UTC
        let text = RetroClockFormat.string(for: midnight, timeZone: utc, locale: Locale(identifier: "en_US"))
        #expect(plain(text) == "12:00 AM")
    }

    @Test func accessibilityLabelSpeaksTheTime() {
        let label = RetroClockFormat.accessibilityLabel(
            for: date, timeZone: utc, locale: Locale(identifier: "de_DE")
        )
        #expect(plain(label) == "Time, 14:05")
    }

    @Test func secondsUntilNextMinute() {
        #expect(RetroClockFormat.secondsUntilNextMinute(after: date) == 30)
        let onTheMinute = Date(timeIntervalSince1970: 1_705_327_500)
        #expect(RetroClockFormat.secondsUntilNextMinute(after: onTheMinute) == 60)
        let almost = Date(timeIntervalSince1970: 1_705_327_559.5)
        #expect(RetroClockFormat.secondsUntilNextMinute(after: almost) == 0.5)
        let justAfter = Date(timeIntervalSince1970: 1_705_327_500.25)
        #expect(RetroClockFormat.secondsUntilNextMinute(after: justAfter) == 59.75)
    }

    @Test func secondsUntilNextMinuteStaysInRange() {
        var seconds = -125.0
        while seconds < 500 {
            let value = RetroClockFormat.secondsUntilNextMinute(after: Date(timeIntervalSince1970: seconds))
            #expect(value > 0 && value <= 60, "at \(seconds): \(value)")
            seconds += 7.3
        }
        #expect(RetroClockFormat.secondsUntilNextMinute(after: Date(timeIntervalSince1970: -10)) == 10)
        #expect(RetroClockFormat.secondsUntilNextMinute(after: Date(timeIntervalSince1970: .nan)) == 60)
    }
}
