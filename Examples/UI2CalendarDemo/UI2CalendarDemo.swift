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
        let year = Year(), draft = GoalsDraft(), style = StyleSheet.app(.dark)

        // The month's dialog has a different structure for each month, so it is made when shown.
        func open(_ month: Int) {
            context.addModalLayer("month") { Layout(year, style: style, .month(month, of: year).dialog(width: 300)) }
            context.showModalLayer("month", [.fade, .blur])
        }
        context.addModalLayer("goals", Layout(draft, style: style, .goals().dialog(width: 440)))
        context.addModalLayer("clear", Layout(year, style: style, .vStack(.sections, [
            .text("Clear all marked days?", .heading),
            .text("This can't be undone.", .info),
            .hStack([.dismiss(.cancel), .dismiss(.ok)]).hAlign(.end),
        ]).dialog(width: 300)))

        let title: UIElement<Year> = .text(\.title, .title)
        let buttons: UIElement<Year> = .hStack([
            .button("Goals") { year in
                draft.load(from: year)
                context.showModalLayer("goals", [.fade, .blur]) { if $0 == .ok { draft.save(to: year) } }
            },
            .button("Clear", .secondary) { year in
                context.showModalLayer("clear", [.fade, .blur]) { if $0 == .ok { year.clear() } }
            },
        ]).keepWidth()

        layout = Layout(year, style: style, .vStack(.page, [
            .firstFitting([
                .hStack([title, .hSpacer(), .summary(), .hSpacer(), buttons]),
                .vStack([.hStack([title, .hSpacer(), buttons]), UIElement.summary().hAlign(.center)]),
            ]),
            .firstFitting([
                UIElement.days(of: year, open: open).hAlign(.center),
                .bars(of: year, open: open),
            ]),
        ]))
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
        tag(.dialog).frame(width: width).centered().tag(.margin)
    }
}

extension UIElement<Year> {
    /// How many days each goal has.
    static func summary() -> UIElement {
        var parts: [UIElement] = []
        for goal in 1...3 {
            if goal > 1 { parts.append(.empty.tag(.separator).show(\.[hasGoal: goal])) }
            parts.append(.hStack(.goal(goal), [.empty.tag(.dot), .text(\.[goalText: goal])]).show(\.[hasGoal: goal]))
        }
        return .hStack(parts).keepWidth().tag(.summary)
    }

    /// A button for every day, a month to a row.
    static func days(of year: Year, open: @escaping @MainActor (Int) -> Void) -> UIElement {
        var cells: [UIElement] = []
        for (month, length) in year.monthLengths.enumerated() {
            cells.append(.button(Year.monthNames[month], .secondary) { _ in open(month) })
            var days: [UIElement] = []
            for number in 1...length { days.append(.day(number, of: month, in: year)) }
            cells.append(.hStack(.days, days))
        }
        return .grid(columns: 2, alignment: .stretch, cells).tag(.year)
    }

    /// A bar for every month.
    static func bars(of year: Year, open: @escaping @MainActor (Int) -> Void) -> UIElement {
        var cells: [UIElement] = []
        for (month, length) in year.monthLengths.enumerated() {
            let first = year.firstDay(ofMonth: month)
            cells.append(.text(Year.monthNames[month]))
            cells.append(.button(MonthFace(days: first..<first + length)) { _ in open(month) }.tag(.bar))
        }
        return .grid(columns: 2, cells).tag(.year)
    }

    /// One month as a calendar page.
    static func month(_ month: Int, of year: Year) -> UIElement {
        var cells: [UIElement] = Array(repeating: .empty, count: (year.firstWeekday + year.firstDay(ofMonth: month) - 1) % 7)
        for number in 1...year.monthLengths[month] { cells.append(.day(number, of: month, in: year)) }
        return .vStack(.sections, [
            .hStack([.text(\.title), .hSpacer(), .text(Year.monthNames[month]), .hSpacer(), .dismiss(.cancel)]),
            .grid(equalColumns: 7, cells).tag(.month),
        ])
    }

    static func day(_ number: Int, of month: Int, in year: Year) -> UIElement {
        let day = year.firstDay(ofMonth: month) + number - 1
        return .button(DayFace(day: day, number: number)) { $0.cycle(day) }.tag(.day).enable(\.[isOver: day])
    }
}

extension UIElement<GoalsDraft> {
    /// How many goals there are, and their names.
    static func goals() -> UIElement {
        var rows: [UIElement] = []
        for goal in 1...3 {
            rows.append(.hStack(.field, [
                .empty.tag(.goal(goal), .dot),
                .textField(\.names[goal - 1], placeholder: "Name"),
            ]).enable(\.[isUsed: goal]))
        }
        return .vStack(.sections, [
            .hStack([
                .text("Goals", .heading), .hSpacer(),
                .text("How many", .info),
                .choice([("1", 1), ("2", 2), ("3", 3)], selection: \.count),
            ]),
            UIElement.vStack(.sections, rows).startsFocused(),
            .hStack([.dismiss(.cancel), .dismiss(.ok).enable(\.isValid)]).hAlign(.end),
        ])
    }
}
