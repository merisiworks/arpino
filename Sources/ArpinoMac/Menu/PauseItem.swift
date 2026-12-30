/// What the Pause item of the menu offers. The Pause keys do the same.
///
/// A Pause works in every state in which Arpino can take a key: it lets go of every button and key, closes what is
/// open, and keeps Arpino stopped until Resume. A Resume is offered only where it is needed and can work. All other
/// stops end by themselves.
public enum PauseItem: Equatable, Sendable {
    case pause
    /// macOS has not confirmed that every button is up. The Pause asks once more, and its name says so.
    case releaseAndPause
    case resume
    /// Arpino starts or quits, and takes no key.
    case unavailable
}
