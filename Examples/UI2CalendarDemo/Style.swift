import Jynx
import JynxUI2

/// What the parts of the layouts are.
extension StyleTag {
    static let page = StyleTag("page")
    static let title = StyleTag("title")
    static let info = StyleTag("info")
    /// All months under each other.
    static let year = StyleTag("year")
    /// The days of one month, in a row.
    static let days = StyleTag("days")
    /// One day, as a button.
    static let day = StyleTag("day")
    /// One month as a calendar page.
    static let month = StyleTag("month")
    /// One month as a bar.
    static let bar = StyleTag("bar")
    static let summary = StyleTag("summary")
    static let separator = StyleTag("separator")
    /// Something in the colour of a goal, from 1.
    static func goal(_ goal: Int) -> StyleTag { StyleTag("goal \(goal)") }
    /// A dot in the colour of the text around it.
    static let dot = StyleTag("dot")

    static let dialog = StyleTag("dialog")
    /// The space to keep around a dialog.
    static let margin = StyleTag("margin")
    static let heading = StyleTag("heading")
    static let sections = StyleTag("sections")
    static let field = StyleTag("field")
}

/// The colours of marked days, for the faces that draw them.
struct GoalColors: StyleValues {
    var unmarked = Color(hex: 0x534B58)
    var goals = [Color(hex: 0x18F079), Color(hex: 0xF0B018), Color(hex: 0x1888F0)]

    init(_ theme: Theme) {}

    /// 0 for no goal.
    subscript(mark: Int) -> Color { mark == 0 ? unmarked : goals[mark - 1] }
}

/// What they look like.
extension StyleSheet {
    static func app(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(theme)
        sheet.add(.page) { $0.padding = EdgeInsets(all: 20); $0.gap.height = 12 }
        sheet.add(.title) { $0.text.size = 22 }
        sheet.add(.info) { $0.text.color = theme.mutedText }
        sheet.add(.year) { $0.gap = Size(width: 12, height: 6) }
        sheet.add(.days) { $0.gap.width = 2 }
        sheet.add(.day) { $0.minSize = Size(width: 28, height: 28); $0.text.size = 14 }
        sheet.addForTouch(.day) { $0.minSize = Size(width: 40, height: 40); $0.text.size = 18 }
        sheet.add(.month) { _ in }
        sheet.addForTouch(.month) { $0.gap = Size(width: 4, height: 4) }
        sheet.add(.bar) { $0.minSize.height = 28 }
        sheet.addForTouch(.bar) { $0.minSize.height = 36 }
        sheet.add(.summary) { $0.padding = EdgeInsets(all: 12); $0.outline = Outline(theme.border); $0.cornerRadius = 10 }
        sheet.add(.separator) { $0.minSize = Size(width: 3, height: 22); $0.fill = theme.border }
        for (i, color) in GoalColors(theme).goals.enumerated() { sheet.add(.goal(i + 1)) { $0.text.color = color } }
        sheet.add(.dot) { $0.minSize = Size(width: 12, height: 12); $0.fill = $0.text.color; $0.cornerRadius = .infinity }

        sheet.add(.dialog) {
            $0.padding = EdgeInsets(all: 20)
            $0.fill = theme.surface
            $0.outline = Outline(theme.border)
            $0.cornerRadius = 12
        }
        sheet.add(.margin) { $0.padding = EdgeInsets(all: 16) }
        sheet.addForTouch(.margin) { $0.padding = EdgeInsets(all: 8) }
        sheet.add(.heading) { $0.text.size = 18 }
        sheet.add(.sections) { $0.gap.height = 14 }
        sheet.add(.field) { $0.gap.width = 10 }
        return sheet
    }
}
