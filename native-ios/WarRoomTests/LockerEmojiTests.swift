import Foundation
import Testing
@testable import WarRoom

struct LockerEmojiTests {
    @Test func unreadDatesSupportServerFractionalTimestamps() {
        #expect(LeagueAttentionStore.messageDate("2026-09-14T20:00:01.123456+00:00") != nil)
        #expect(LeagueAttentionStore.messageDate("2026-09-14T20:00:01Z") != nil)
        #expect(LeagueAttentionStore.messageDate("bad date") == nil)
    }
    @Test @MainActor func readingTrafficClearsOnlyThatUsersLeagueAndNewTrafficReturns() {
        let league = UUID(), user = UUID(), other = UUID()
        func message(_ date: String) -> LockerMessage {
            LockerMessage(id: UUID(), leagueId: league, userId: other, body: "Hello", createdAt: date, profiles: nil, lockerMessageReactions: [])
        }
        let first = message("2026-09-14T20:00:01.123456+00:00")
        #expect(LeagueAttentionStore.unreadLockerMessages([first], leagueId: league, userId: user) == 1)
        LeagueAttentionStore.markLockerRead(leagueId: league, userId: user, messages: [first])
        #expect(LeagueAttentionStore.unreadLockerMessages([first], leagueId: league, userId: user) == 0)
        #expect(LeagueAttentionStore.unreadLockerMessages([first], leagueId: league, userId: UUID()) == 1)
        let next = message("2026-09-14T20:00:02.123456+00:00")
        #expect(LeagueAttentionStore.unreadLockerMessages([first, next], leagueId: league, userId: user) == 1)
        LeagueAttentionStore.markLockerRead(leagueId: league, userId: user, messages: [first, next])
        LeagueAttentionStore.markLockerRead(leagueId: league, userId: user, messages: [first])
        #expect(LeagueAttentionStore.unreadLockerMessages([first, next], leagueId: league, userId: user) == 0)
    }
    @Test func supportsComposedEmoji() {
        for emoji in ["😂", "👍🏽", "🇺🇸", "👨‍👩‍👧‍👦", "🏳️‍🌈", "1️⃣", "🫩", "❤️", "👩🏽‍🚀"] {
            #expect(LockerTextPolicy.isReaction(emoji))
        }
        for text in ["", "1", "#", "hello", "🔥😂", " "] {
            #expect(!LockerTextPolicy.isReaction(text))
        }
    }
    @Test func textBudgetNeverSplitsAnEmoji() {
        let family = "👨‍👩‍👧‍👦"
        let input = String(repeating: "a", count: 277) + family
        #expect(LockerTextPolicy.fitted(input) == String(repeating: "a", count: 277))
        let fitted = LockerTextPolicy.fitted(String(repeating: family, count: 100))
        #expect(LockerTextPolicy.length(fitted) <= 280)
        #expect(fitted.allSatisfy { String($0) == family })
        #expect(LockerTextPolicy.fitted("Go team 👍🏽") == "Go team 👍🏽")
    }
    @Test func customReactionsAreVisibleAndNotDuplicated() {
        #expect(LockerTextPolicy.reactions(existing: ["🔥", "👍🏽", "👍🏽"]) == ["😂", "🔥", "💀", "🤡", "👍🏽"])
    }
}
