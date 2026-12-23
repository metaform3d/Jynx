import Jynx
import Observation

/// A list in a model that a UI can show with `.list(row, \.tasks)`, and edit in the ways the
/// list allows. The UI only asks: the list makes each change to its own items, or doesn't.
///
///     extension TaskList: ListModel {
///         var behaviors: ListBehaviors { isLocked ? [] : [.delete, .move] }
///         func delete(_ item: Task) { items.remove(item) }
///         func move(_ item: Task, to index: Int) { items.move(item, to: index) }
///     }
@MainActor
public protocol ListModel: AnyObject, Observable {
    associatedtype Item: AnyObject & Observable
    /// In order, each one once. Rows follow their items: when the list changes, the row of an
    /// item that is still there keeps its state.
    var items: [Item] { get }
    /// What the UI offers to do. None by default.
    var behaviors: ListBehaviors { get }
    /// For `.delete`: the user asked to delete `item`.
    func delete(_ item: Item)
    /// For `.move`: the user dragged `item` to where it should be at `index` in the new order.
    func move(_ item: Item, to index: Int)
}

/// Ways a list can be edited in the UI.
public struct ListBehaviors: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Rows have a mark that deletes them.
    public static let delete = ListBehaviors(rawValue: 1)
    /// Rows have a grip to drag them to another position.
    public static let move = ListBehaviors(rawValue: 2)
}

extension ListModel {
    public var behaviors: ListBehaviors { [] }
    public func delete(_ item: Item) { assertionFailure("\(Self.self) has the .delete behavior, but no delete(_:)") }
    public func move(_ item: Item, to index: Int) { assertionFailure("\(Self.self) has the .move behavior, but no move(_:to:)") }

    /// `items`, without any repeats: a row stands for one object, and can't be in two places.
    var uniqueItems: [Item] {
        var seen: Set<ObjectIdentifier> = []
        return items.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }
}

/// For the usual `ListModel`, which keeps its items in an array.
extension Array where Element: AnyObject {
    /// Removes `item`, if it is there.
    public mutating func remove(_ item: Element) {
        removeAll { $0 === item }
    }

    /// Moves `item`, if it is there, to be at `index` in the new order.
    public mutating func move(_ item: Element, to index: Int) {
        guard let old = firstIndex(where: { $0 === item }) else { return }
        remove(at: old)
        insert(item, at: Swift.min(Swift.max(0, index), count))
    }
}
