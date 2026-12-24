import Synchronization

/// A Bool that can be set from any thread, as observation's `onChange` may be.
package final class AtomicFlag: Sendable {
    private let value: Atomic<Bool>

    package init(_ isSet: Bool = false) { value = Atomic(isSet) }

    package var isSet: Bool {
        get { value.load(ordering: .acquiring) }
        set { value.store(newValue, ordering: .releasing) }
    }
}
