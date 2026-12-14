# Version 3.5 (34)

- Reply to a Locker Room post, quote its context, and jump back to the original.
- Attach a private photo from your phone, preview/remove it, and preserve the draft if sending fails.
- Choose emoji reactions from the iPhone keyboard; composed emoji stay intact at the message limit.
- Refresh messages every four seconds while the room is visible and active. Reading earlier messages is not interrupted; a New messages button returns to the latest post.
- Clear viewed Locker Room and announcement alerts immediately. Read markers are scoped to the account and league, and correctly parse fractional server timestamps.
- Show or hide typed passwords.
- Refresh Members Top 12 every five seconds while visible, explain total ballot points, and fix zero-first-place-vote tie-breaking on the server.
- Provide a local-only interactive simulator preview for replies, photos and reactions.
- Delete a league owner's account without requiring a separate handoff. Transfer to an active human (deputy first), or close/hide an empty league while retaining anonymized competitive history.

Chat push alerts are not implemented in this build. The current notification worker covers cards, announcements and results. Read state is stored per device; cross-device read synchronization is not part of this release.

Validation and deployment evidence are kept separately from the release artifact. No App Store review submission is implied by this file.
