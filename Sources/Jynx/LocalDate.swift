// Today's date in the user's time zone, natively and in the browser.
#if os(Linux)
import Glibc
#elseif os(WASI)
import JavaScriptKit
#endif

/// A calendar date in the user's local time zone. `month` is 1...12, `day` 1...31.
public struct LocalDate: Hashable, Comparable, Sendable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Today, from the system clock. Natively via `localtime_r` (honours `TZ`); in the browser
    /// via JavaScript's `Date`, since WASI's C library has no time zones and would give UTC.
    public static func today() -> LocalDate {
        #if os(WASI)
        let now = JSDate()
        return LocalDate(year: now.fullYear, month: now.month + 1, day: now.date)
        #else
        var now = time(nil)
        var parts = tm()
        localtime_r(&now, &parts)
        return LocalDate(year: Int(parts.tm_year) + 1900, month: Int(parts.tm_mon) + 1, day: Int(parts.tm_mday))
        #endif
    }

    public static func < (a: LocalDate, b: LocalDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// ISO 8601, e.g. "2026-12-18".
    public var description: String {
        func pad(_ n: Int, _ width: Int) -> String {
            let s = String(n)
            return String(repeating: "0", count: max(0, width - s.count)) + s
        }
        return "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))"
    }
}
