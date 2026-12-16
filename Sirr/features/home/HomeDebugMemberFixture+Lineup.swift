#if DEBUG
import Foundation

extension HomeDebugMemberFixture {
    /// Every fixture exercise is minted in this one block of ids, by hand, and
    /// none of them exists on a server. Matching the block rather than listing
    /// the exercises means a tryout added later is covered without anyone
    /// remembering to come back here.
    private static let eventIDBlock = "E3B00000-0000-4000-8000-"

    /// Whether a lineup for this exercise lives on the device alone: read from
    /// the cache, and saved and published no further than it.
    ///
    /// A signed-out tester never noticed the difference: the read threw and
    /// the cache was kept. A signed-in one got an honest "no lineup" back for
    /// an exercise the server has never heard of, which emptied the cache and
    /// with it the split he had just saved, so the order he arranged on the
    /// court was gone the next time the exercise page drew it.
    ///
    /// The man-of-the-match exercise keeps answering without the fixture
    /// switch, as it did before this rule existed.
    static func keepsLineupOnDevice(_ eventID: UUID) -> Bool {
        eventID == matchAwardEventID
            || (isEnabled && eventID.uuidString.hasPrefix(eventIDBlock))
    }
}
#endif
