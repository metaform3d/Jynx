// Numbers as text for labels and overlays, without Foundation. Not localized: the decimal
// point is ".", the thousands separator ",", and the minus sign "-".

extension BinaryFloatingPoint {
    /// Rounded to at most `decimals` places, without trailing zeros unless `fixed`:
    /// `1.5.formatted(decimals: 2)` is "1.5", `0.25` gives "0.25", `2.0` gives "2", and
    /// `1.5.formatted(decimals: 2, fixed: true)` is "1.50". `grouping` puts commas between
    /// thousands ("12,345.6"). Halves round away from zero.
    public func formatted(decimals: Int, fixed: Bool = false, grouping: Bool = false) -> String {
        let value = Double(self)
        guard value.isFinite else { return value.isNaN ? "NaN" : (value < 0 ? "-∞" : "∞") }
        let places = max(0, min(decimals, 15))
        var scale = 1.0
        for _ in 0..<places { scale *= 10 }
        let scaled = (abs(value) * scale).rounded()
        // Past what an integer holds exactly, there are no decimals left to show anyway.
        guard scaled < 9.0e18 else { return (value < 0 ? "-" : "") + groupDigits(String(describing: abs(value)), grouping) }

        let units = UInt64(scaled)
        let divisor = UInt64(scale)
        var whole = String(units / divisor)
        if grouping { whole = groupDigits(whole, true) }
        var fraction = ""
        if places > 0 {
            let digits = String(units % divisor)
            fraction = String(repeating: "0", count: places - digits.count) + digits
            if !fixed {
                while fraction.last == "0" { fraction.removeLast() }
            }
        }
        let sign = value < 0 && units != 0 ? "-" : ""  // no "-0"
        return sign + whole + (fraction.isEmpty ? "" : "." + fraction)
    }

    /// As a percentage, where 1 is 100%: `0.5.percent()` is "50%", `0.125.percent(decimals: 1)`
    /// is "12.5%".
    public func percent(decimals: Int = 0) -> String {
        (self * 100).formatted(decimals: decimals) + "%"
    }
}

extension BinaryInteger {
    /// With commas between thousands when `grouping`: `1234567.formatted(grouping: true)` is
    /// "1,234,567".
    public func formatted(grouping: Bool) -> String {
        let digits = String(self.magnitude)
        return (self < 0 ? "-" : "") + (grouping ? groupDigits(digits, true) : digits)
    }

    /// The count with a noun, singular or plural to match: `1.counted("ball")` is "1 ball",
    /// `3.counted("ball")` is "3 balls", `2.counted("mouse", plural: "mice")` is "2 mice".
    /// The plural is the noun plus "s" unless given.
    public func counted(_ singular: String, plural: String? = nil) -> String {
        "\(self) " + (self == 1 ? singular : plural ?? singular + "s")
    }
}

/// "1234567" -> "1,234,567" (digits only, or digits then a fraction, which is left alone).
private func groupDigits(_ text: String, _ grouping: Bool) -> String {
    guard grouping else { return text }
    let point = text.firstIndex { !$0.isNumber } ?? text.endIndex
    let digits = Array(text[..<point])
    guard digits.count > 3 else { return text }
    var result = ""
    for (i, digit) in digits.enumerated() {
        if i > 0 && (digits.count - i) % 3 == 0 { result.append(",") }
        result.append(digit)
    }
    return result + text[point...]
}
