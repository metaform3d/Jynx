import Jynx

extension AppContext {
    /// Shows a dialog in which the user chooses where a `UserStore` keeps their data, signs in, and settles
    /// conflicts. Opening it loads the sign-in scripts of Google and Apple, if the store offers them.
    public func showUserStoreDialog(_ store: UserStore, theme: Theme = .light) {
        store.prepare()
        let name = "jynx.userStore"
        guard !shownModalLayers.contains(name) else { return }
        addModalLayer(name) { Layout(store, style: .userStoreDialog(theme), .userStoreDialog(store.services)) }
        showModalLayer(name)
    }
}

extension StyleTag {
    fileprivate static let dialog = StyleTag("jynx.userStore.dialog")
    fileprivate static let title = StyleTag("jynx.userStore.title")
    fileprivate static let note = StyleTag("jynx.userStore.note")
    fileprivate static let warning = StyleTag("jynx.userStore.warning")
}

extension StyleSheet {
    static func userStoreDialog(_ theme: Theme) -> StyleSheet {
        var sheet = StyleSheet(theme)
        sheet.add(.dialog) {
            $0.padding = EdgeInsets(all: 20)
            $0.gap.height = 14
            $0.fill = theme.surface
            $0.outline = Outline(theme.border)
            $0.cornerRadius = 14
        }
        sheet.add(.title) { $0.text.size = 20 }
        sheet.add(.note) { $0.text.size = 13; $0.text.color = theme.mutedText }
        sheet.add(.warning) { $0.text.color = Color(hex: 0xD9483B) }
        return sheet
    }
}

extension UIElement where Model == UserStore {
    static func userStoreDialog(_ services: [UserStore.Place]) -> UIElement {
        var parts: [UIElement] = [
            .hStack([.text("Where your data is kept", .title), .hSpacer(), .dismiss(.cancel)]),
            .text(\.summary),
            .text(\.noticeText, .warning).show(\.hasNotice),
            .button(\.signInTitle) { $0.use($0.place) }.enable(\.canSignIn).show(\.isSignedOut),
            .button("Try again") { $0.syncNow() }.show(\.hasFailed),
            .vStack([
                .button(\.keepServiceTitle) { $0.resolve(keeping: .service) },
                .button(\.keepDeviceTitle) { $0.resolve(keeping: .device) },
            ]).show(\.isInConflict),
        ]
        if !services.isEmpty {
            parts += [.hDivider(), .text("Move it to:")]
            if services.contains(.google) {
                parts.append(.button("Google Drive", .secondary) { $0.use(.google) }.enable(\.canUseGoogle).show(\.isElsewhereThanGoogle))
            }
            if services.contains(.iCloud) {
                parts.append(.button("iCloud", .secondary) { $0.use(.iCloud) }.enable(\.canUseICloud).show(\.isElsewhereThanICloud))
            }
            parts += [
                .button(\.localTitle, .secondary) { $0.use(.local) }.show(\.isInService),
                .text(\.leftoverText, .note).show(\.hasLeftover),
                .button("Delete that copy", .secondary) { $0.deleteLeftover() }.enable(\.canDeleteLeftover).show(\.hasLeftover),
                .text("You sign in with Google or Apple in their own window, so this app never sees your password. "
                      + "It can reach only its own data there, not your files.", .note),
            ]
        }
        return .vStack(.dialog, parts).frame(width: 340).centered()
    }
}

/// What the dialog shows.
extension UserStore {
    var summary: String {
        switch status {
        case .local: "In \(place.title) only."
        case .signedOut: "In \(place.title), but you need to sign in again. Until then, changes are kept in \(Place.local.title)."
        case .syncing: "In \(place.title). Checking for changes…"
        case .synced: "In \(place.title), and up to date."
        case .conflict: "Your data in \(Place.local.title) and in \(place.title) are different. Which do you want to keep?"
        case .failed(let reason): "In \(place.title), but it can't be reached now: \(reason). Changes are kept in \(Place.local.title)."
        }
    }
    var hasNotice: Bool { notice != nil }
    var noticeText: String { notice ?? "" }

    var isSignedOut: Bool { status == .signedOut }
    var canSignIn: Bool { ready.contains(place) }
    var signInTitle: String { "Sign in to \(place.title)" }
    var hasFailed: Bool { if case .failed = status { true } else { false } }
    var isInConflict: Bool { if case .conflict = status { true } else { false } }
    var keepServiceTitle: String { "Keep what is in \(place.title)" }
    var keepDeviceTitle: String { "Keep what is in \(Place.local.title)" }

    var isInService: Bool { place != .local }
    var isElsewhereThanGoogle: Bool { place != .google }
    var isElsewhereThanICloud: Bool { place != .iCloud }
    var canUseGoogle: Bool { ready.contains(.google) && status != .syncing }
    var canUseICloud: Bool { ready.contains(.iCloud) && status != .syncing }
    var localTitle: String { Place.local.title.prefix(1).uppercased() + Place.local.title.dropFirst() + " only" }

    var hasLeftover: Bool { leftover != nil }
    var leftoverText: String {
        "There is still a copy in \(leftover?.title ?? ""). Your other devices may be using it."
    }
}
