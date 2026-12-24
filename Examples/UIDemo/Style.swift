import Jynx
import JynxUI2

/// What the parts of the layout are.
extension StyleTag {
    static let page = StyleTag("page")
    static let heading = StyleTag("heading")
    static let badge = StyleTag("badge")
    static let task = StyleTag("task")
    static let done = StyleTag("done")
    static let success = StyleTag("success")
    static let settings = StyleTag("settings")
    static let progressRing = StyleTag("progressRing")
}

/// What they look like.
extension StyleSheet {
    static func app(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(theme)
        sheet.add(.page) { $0.padding = EdgeInsets(all: 20); $0.gap.height = 14 }
        sheet.add(.heading) { $0.text.size = 26 }
        sheet.add(.badge) {
            $0.padding = EdgeInsets(horizontal: 10, vertical: 3)
            $0.fill = theme.control
            $0.cornerRadius = 12
            $0.text.color = theme.mutedText
        }
        sheet.add(.task) {
            $0.padding = EdgeInsets(horizontal: 12, vertical: 8)
            $0.gap.width = 12
            $0.fill = theme.surface
            $0.cornerRadius = 10
        }
        sheet.add(.done) { $0.text.color = theme.mutedText }
        sheet.add(.success) { $0.text.color = .success }
        sheet.add(.settings) { $0.gap.width = 24 }
        sheet.add(.progressRing) { $0.minSize = Size(width: 34, height: 34) }
        return sheet
    }
}

extension Color {
    static let success = Color(hex: 0x29B36B)
}
