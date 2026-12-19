/// The app used a Jynx API in a way that stops something it expects from happening: showing a
/// modal layer under a name never registered, two `Persistent` values saving under one key...
///
/// Jynx stays as forgiving as it can, and carries on after this with a sensible fallback. But a
/// mistake like these is confusing to track down from its effects (or a line in a log), so in
/// debug builds this stops right here with `fatalError`: under a debugger, the backtrace leads
/// to the app's own call that caused it. Release builds print the message (once) and carry on.
///
/// Not for harmless repeats (dismissing when nothing is shown), or for trouble from outside the
/// app (a full disk, a missing file): those are handled or reported where they happen.
@MainActor
public func clientAPIUsageError(_ message: @autoclosure () -> String,
                                file: StaticString = #fileID, line: UInt = #line) {
    let text = message()
    if let handler = APIUsageErrors.handler {
        handler(text)
        return
    }
    #if DEBUG
    fatalError("Jynx API usage error: \(text)", file: file, line: line)
    #else
    guard APIUsageErrors.reported.insert(text).inserted else { return }
    print("Jynx API usage error: \(text)")
    #endif
}

/// Settings for `clientAPIUsageError`.
@MainActor
public enum APIUsageErrors {
    /// Gets the messages instead of the usual stop (or print), e.g. for tests that check them.
    public static var handler: (@MainActor (String) -> Void)?
    /// Messages already printed, so a mistake in a loop is printed once.
    static var reported: Set<String> = []
}
