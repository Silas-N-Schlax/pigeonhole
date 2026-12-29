/// The window macOS says a key press was meant for. With a diff open that
/// can still be the diff just after the board comes up, and both have keys
/// like 1 and 2.
public enum KeySource {
    case board, diff, other, nowhere

    /// The board hides as soon as you click away, so while it's showing
    /// it's what you're looking at.
    public func goesToBoard(isShowing: Bool) -> Bool { isShowing && self != .other }
}
