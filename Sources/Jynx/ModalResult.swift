/// How a modal layer was closed: passed to the completion given to `showModalLayer`.
public enum ModalResult: Hashable, Sendable {
    case ok
    case cancel
    /// Anything else, for modals with more than two ways out ("save", "discard"...).
    case custom(String)
}
