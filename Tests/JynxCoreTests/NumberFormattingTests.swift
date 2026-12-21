import Testing
import JynxCore

@Suite struct NumberFormattingTests {
    @Test func decimalsDropTrailingZeros() {
        #expect(1.5.formatted(decimals: 2) == "1.5")
        #expect(0.25.formatted(decimals: 2) == "0.25")
        #expect(2.0.formatted(decimals: 2) == "2")
        #expect(0.05.formatted(decimals: 2) == "0.05")
        #expect(3.14159.formatted(decimals: 3) == "3.142")
        #expect(59.6.formatted(decimals: 0) == "60")
        #expect(Float(0.5).formatted(decimals: 1) == "0.5")
    }

    @Test func fixedKeepsThem() {
        #expect(1.5.formatted(decimals: 2, fixed: true) == "1.50")
        #expect(2.0.formatted(decimals: 1, fixed: true) == "2.0")
        #expect(0.0.formatted(decimals: 0, fixed: true) == "0")
    }

    @Test func signs() {
        #expect((-0.5).formatted(decimals: 1) == "-0.5")
        #expect((-2.5).formatted(decimals: 0) == "-3")  // halves round away from zero
        #expect((-0.001).formatted(decimals: 2) == "0")  // no "-0"
        #expect((-1234.5).formatted(decimals: 1, grouping: true) == "-1,234.5")
    }

    @Test func grouping() {
        #expect(1234567.89.formatted(decimals: 2, grouping: true) == "1,234,567.89")
        #expect(999.0.formatted(decimals: 0, grouping: true) == "999")
        #expect(1000.0.formatted(decimals: 0, grouping: true) == "1,000")
        #expect(1234567.formatted(grouping: true) == "1,234,567")
        #expect((-1234).formatted(grouping: true) == "-1,234")
        #expect(1234.formatted(grouping: false) == "1234")
    }

    @Test func outOfRange() {
        #expect(Double.infinity.formatted(decimals: 2) == "∞")
        #expect((-Double.infinity).formatted(decimals: 2) == "-∞")
        #expect(Double.nan.formatted(decimals: 2) == "NaN")
        #expect(1e20.formatted(decimals: 2) == "1e+20")
    }

    @Test func percentages() {
        #expect(0.5.percent() == "50%")
        #expect(1.0.percent() == "100%")
        #expect(0.125.percent(decimals: 1) == "12.5%")
    }

    @Test func counts() {
        #expect(1.counted("ball") == "1 ball")
        #expect(0.counted("ball") == "0 balls")
        #expect(3.counted("ball") == "3 balls")
        #expect(2.counted("mouse", plural: "mice") == "2 mice")
    }
}
