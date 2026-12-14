import Foundation
import XCTest
#if canImport(WarRoom)
@testable import WarRoom
#endif

final class PostseasonSyncTests: XCTestCase {
    @MainActor func testWebsiteEntryAndClock() throws {
        let json = #"{"league_id":"A7777777-7777-4777-8777-777777777777","user_id":"B7777777-7777-4777-8777-777777777777","season_key":2026,"bowl_picks":{"a":"Tulsa"},"bowl_allocations":{},"dead_hand":false,"cfp_picks":{"r1a":"Texas"}}"#
        let row = try JSONDecoder().decode(CfbPostseasonEntry.self,from:Data(json.utf8))
        XCTAssertEqual(row.cfpPicks["r1a"],"Texas")
        XCTAssertEqual(row.bowlPicks["a"],"Tulsa")
        let time = PostseasonTime(game_id:"q2",kickoff:"2027-01-01T21:00:00+00:00",away:nil,home:nil)
        XCTAssertEqual(PostseasonSync.year(try XCTUnwrap(time.date)),2026)
    }
    @MainActor func testLateEntryAndOfficialWinners() throws {
        let now = Date()
        var state = PostseasonSync()
        state.seeds = (1...12).map { "T" + String($0) }
        state.times = ["r1a":now,"r1b":now.addingTimeInterval(60),"q1":now.addingTimeInterval(120)]
        state.winners = ["r1a":"T12"]
        XCTAssertNil(state.edited("r1a",team:"T5",at:now))
        XCTAssertEqual(state.edited("r1b",team:"T9",at:now)?["r1b"],"T9")
        XCTAssertEqual(state.edited("q1",team:"T12",at:now)?["q1"],"T12")
        XCTAssertNil(state.edited("q1",team:"T5",at:now))
        XCTAssertTrue(state.locked("r1b",at:now.addingTimeInterval(60)))
    }
    @MainActor func testEditsAndScoring() throws {
        var state = PostseasonSync()
        state.seeds = (1...12).map { "T" + String($0) }
        state.bracket = ["r1a":"T5","q1":"T5","s1":"T5","final":"T5","q4":"T3"]
        let now = Date()
        state.times = ["r1a":now.addingTimeInterval(30)]
        XCTAssertEqual(state.edited("r1a",team:"T12",at:now),["r1a":"T12","q4":"T3"])
        state.bowls = ["a":"Tulsa","b":"BYU"]
        state.covers = ["a":"Tulsa","b":"PUSH","c":"Wisconsin"]
        state.winners = ["r1a":"T5","q1":"T5","s1":"T5","final":"T5"]
        XCTAssertEqual(state.bowlPoints,4)
        XCTAssertEqual(state.cfpPoints,15)
    }
}
