import Jynx
import Observation

/// A year of days, each marked with one of up to three goals. Days are counted from 1.
@Observable @MainActor
final class Year {
    static let monthNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    let number = 2026
    let monthLengths = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    /// 0 is the first column of the calendar. 1 January 2026 is a Thursday.
    let firstWeekday = 4
    let today = 200
    var goalCount = 3
    var goalNames = ["Walk", "Read", "Sleep"]
    /// By day: 0 for none, or a goal from 1.
    private var marks: [Int: Int] = [:]

    init() {
        for day in 1...150 { marks[day] = (day * day / 7) % 4 }
    }

    func firstDay(ofMonth month: Int) -> Int { 1 + monthLengths[..<month].reduce(0, +) }

    func cycle(_ day: Int) { marks[day] = (self[mark: day] + 1) % (goalCount + 1) }

    func clear() { marks = [:] }
}

/// What the UI shows.
extension Year {
    var title: String { "\(number)" }
    subscript(mark day: Int) -> Int { marks[day] ?? 0 }
    subscript(isOver day: Int) -> Bool { day <= today }
    subscript(hasGoal goal: Int) -> Bool { goal <= goalCount }
    subscript(goalText goal: Int) -> String {
        "\(goalNames[goal - 1]): \(marks.values.count { $0 == goal })"
    }
}

/// The goals while they are edited in a dialog. The year gets them on OK.
@Observable @MainActor
final class GoalsDraft {
    var count = 3
    var names = ["", "", ""]

    func load(from year: Year) {
        count = year.goalCount
        names = year.goalNames
    }

    func save(to year: Year) {
        year.goalCount = count
        year.goalNames = names
    }

    var isValid: Bool { names[..<count].allSatisfy { $0.contains { !$0.isWhitespace } } }
    subscript(isUsed goal: Int) -> Bool { goal <= count }
}

/// Colours of the app's own.
extension Theme {
    subscript(goal goal: Int) -> Color {
        switch goal {
        case 1: Color(hex: 0x18F079)
        case 2: Color(hex: 0xF0B018)
        case 3: Color(hex: 0x1888F0)
        default: Color(hex: 0x534B58)
        }
    }
}
