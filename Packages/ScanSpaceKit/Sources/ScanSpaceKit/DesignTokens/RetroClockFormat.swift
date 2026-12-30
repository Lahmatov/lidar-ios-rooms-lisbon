import Foundation

/// The clock cell of the taskbar: hours and minutes in the user's 12- or 24-hour format.
public enum RetroClockFormat {
    /// e.g. "14:05" or "2:05 PM".
    public static func string(for date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        style.locale = locale
        return date.formatted(style)
    }

    /// What VoiceOver reads for the clock cell.
    public static func accessibilityLabel(
        for date: Date, timeZone: TimeZone = .current, locale: Locale = .current
    ) -> String {
        "Time, \(string(for: date, timeZone: timeZone, locale: locale))"
    }

    /// Seconds from `date` to the next full minute, in `(0, 60]`: when the clock has to
    /// redraw. The clock needs one update a minute, not a per-second timer.
    public static func secondsUntilNextMinute(after date: Date) -> TimeInterval {
        let seconds = date.timeIntervalSince1970
        guard seconds.isFinite else { return 60 }
        let intoMinute = seconds - (seconds / 60).rounded(.down) * 60
        let remaining = 60 - intoMinute
        return remaining > 0 ? remaining : 60
    }
}
