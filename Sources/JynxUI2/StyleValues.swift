import Jynx

/// Values for a style that only one kind of control uses, or that an app adds:
///
///     struct GoalColors: StyleValues {
///         var done: Color, missed: Color
///         init(_ theme: Theme) { done = theme.accent; missed = theme.border }
///     }
///
/// A sheet changes them like the rest of a `Style`, `$0[GoalColors.self].done = .green`, and a
/// layer or look reads them the same way. As with the rest, only `text` passes down.
public protocol StyleValues: Equatable, Sendable {
    /// What they are when no tag says anything else.
    init(_ theme: Theme)
}

extension Style {
    public subscript<Values: StyleValues>(_: Values.Type) -> Values {
        get { added.values[ObjectIdentifier(Values.self)] as? Values ?? Values(theme) }
        set { added.values[ObjectIdentifier(Values.self)] = newValue }
    }

    /// The values that tags have changed, by type.
    struct Added: Equatable, Sendable {
        var values: [ObjectIdentifier: any StyleValues] = [:]

        static func == (a: Added, b: Added) -> Bool {
            a.values.count == b.values.count && a.values.allSatisfy { $0.value.equals(b.values[$0.key]) }
        }
    }
}

extension StyleValues {
    fileprivate func equals(_ other: (any StyleValues)?) -> Bool { other as? Self == self }
}
