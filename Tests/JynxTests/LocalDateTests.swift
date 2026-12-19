@testable import Jynx
import Glibc
import Testing

@Test func todayMatchesLocaltime() {
    var now = time(nil)
    var parts = tm()
    localtime_r(&now, &parts)
    let today = LocalDate.today()
    #expect(today.year == Int(parts.tm_year) + 1900)
    #expect(today.month == Int(parts.tm_mon) + 1)
    #expect(today.day == Int(parts.tm_mday))
}

@Test func ordersAndPrints() {
    #expect(LocalDate(year: 2026, month: 1, day: 31) < LocalDate(year: 2026, month: 2, day: 1))
    #expect(LocalDate(year: 2025, month: 12, day: 31) < LocalDate(year: 2026, month: 1, day: 1))
    #expect(LocalDate(year: 2026, month: 3, day: 7).description == "2026-03-07")
}
