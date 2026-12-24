import Jynx
import JynxUI2

/// A year to mark days in: a grid that changes with the width, modal dialogs, and buttons
/// drawn by hand. Everything shrinks a little before it is cut off. Tab, Space, Enter and
/// Escape work everywhere.
@main
struct UI2CalendarDemo: App {
    static let config = AppConfig(title: "JynxUI2 calendar", width: 1100, height: 560, frames: .onDemand)

    let context: AppContext
    let layout: Layout<Year>

    init(context: AppContext) {
        self.context = context
        let year = Year(), draft = GoalsDraft()

        // The month's dialog has a different structure for each month, so it is made when shown.
        func open(_ month: Int) {
            context.addModalLayer("month") { Layout(year, theme: .dark, .month(month, of: year).dialog(width: 300)) }
            context.showModalLayer("month", [.fade, .blur])
        }
        context.addModalLayer("goals", Layout(draft, theme: .dark, .goals().dialog(width: 440)))
        context.addModalLayer("clear", Layout(year, theme: .dark, .vStack(gap: 14, [
            .text("Clear all marked days?", size: 18),
            .text("This can't be undone.", color: \.mutedText),
            .hStack([.dismiss(.cancel), .dismiss(.ok)]).hAlign(.end),
        ]).dialog(width: 300)))

        let title: UIElement<Year> = .text(\.title, size: 22)
        let buttons: UIElement<Year> = .hStack([
            .button("Goals") { year in
                draft.load(from: year)
                context.showModalLayer("goals", [.fade, .blur]) { if $0 == .ok { draft.save(to: year) } }
            },
            .button("Clear", look: .secondary) { year in
                context.showModalLayer("clear", [.fade, .blur]) { if $0 == .ok { year.clear() } }
            },
        ]).keepWidth()

        layout = Layout(year, theme: .dark, .vStack(gap: 12, [
            .firstFitting([
                .hStack([title, .hSpacer(), .summary(), .hSpacer(), buttons]),
                .vStack([.hStack([title, .hSpacer(), buttons]), UIElement.summary().hAlign(.center)]),
            ]),
            .firstFitting([
                UIElement.days(of: year, open: open).hAlign(.center),
                .bars(of: year, open: open),
            ]),
        ]).padding(20))
        layout.show(in: context)
    }

    func update(_ time: FrameTime) {
        layout.arrange(filling: context, shrinkingTo: 0.8)
    }

    func draw(_ frame: GPUFrame) {
        frame.renderPass(clear: Theme.dark.background) { _ in }
    }
}

extension UIElement {
    /// A panel in the middle of the window.
    func dialog(width: Double) -> UIElement {
        padding(20).frame(width: width)
            .background(\.surface, cornerRadius: 12)
            .border(cornerRadius: 12)
            .centered().padding(16)
    }
}

extension UIElement<Year> {
    /// How many days each goal has.
    static func summary() -> UIElement {
        var parts: [UIElement] = []
        for goal in 1...3 {
            if goal > 1 { parts.append(.rectangle(\.border, width: 3, height: 22).show(\.[hasGoal: goal])) }
            parts.append(.hStack([
                .circle(\.[goal: goal], diameter: 12),
                .text(\.[goalText: goal], color: \.[goal: goal]),
            ]).show(\.[hasGoal: goal]))
        }
        return .hStack(parts).keepWidth().padding(12).border(cornerRadius: 10)
    }

    /// A button for every day, a month to a row.
    static func days(of year: Year, open: @escaping @MainActor (Int) -> Void) -> UIElement {
        var cells: [UIElement] = []
        for (month, length) in year.monthLengths.enumerated() {
            cells.append(.button(Year.monthNames[month], look: .secondary) { _ in open(month) })
            var days: [UIElement] = []
            for number in 1...length { days.append(.day(number, of: month, in: year)) }
            cells.append(.hStack(gap: 2, days))
        }
        return .grid(columns: 2, gap: 12, rowGap: 6, alignment: .stretch, cells)
    }

    /// A bar for every month.
    static func bars(of year: Year, open: @escaping @MainActor (Int) -> Void) -> UIElement {
        var cells: [UIElement] = []
        for (month, length) in year.monthLengths.enumerated() {
            let first = year.firstDay(ofMonth: month)
            cells.append(.text(Year.monthNames[month]))
            cells.append(.button(MonthFace(days: first..<first + length)) { _ in open(month) })
        }
        return .grid(columns: 2, gap: 12, rowGap: 6, cells)
    }

    /// One month as a calendar page.
    static func month(_ month: Int, of year: Year) -> UIElement {
        var cells: [UIElement] = Array(repeating: .empty, count: (year.firstWeekday + year.firstDay(ofMonth: month) - 1) % 7)
        for number in 1...year.monthLengths[month] { cells.append(.day(number, of: month, in: year)) }
        return .vStack(gap: 14, [
            .hStack([.text(\.title), .hSpacer(), .text(Year.monthNames[month]), .hSpacer(), .dismiss(.cancel)]),
            .grid(equalColumns: 7, cells),
        ])
    }

    static func day(_ number: Int, of month: Int, in year: Year) -> UIElement {
        let day = year.firstDay(ofMonth: month) + number - 1
        return .button(DayFace(day: day, number: number)) { $0.cycle(day) }.enable(\.[isOver: day])
    }
}

extension UIElement<GoalsDraft> {
    /// How many goals there are, and their names.
    static func goals() -> UIElement {
        var rows: [UIElement] = []
        for goal in 1...3 {
            rows.append(.hStack(gap: 10, [
                .circle(\.[goal: goal], diameter: 12),
                .textField(\.names[goal - 1], placeholder: "Name"),
            ]).enable(\.[isUsed: goal]))
        }
        return .vStack(gap: 14, [
            .hStack([
                .text("Goals", size: 18), .hSpacer(),
                .text("How many", color: \.mutedText),
                .choice([("1", 1), ("2", 2), ("3", 3)], selection: \.count),
            ]),
            UIElement.vStack(gap: 14, rows).startsFocused(),
            .hStack([.dismiss(.cancel), .dismiss(.ok).enable(\.isValid)]).hAlign(.end),
        ])
    }
}
