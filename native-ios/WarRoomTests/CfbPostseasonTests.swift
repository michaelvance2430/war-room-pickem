import Testing
@testable import WarRoom

struct CfbPostseasonTests {
    @Test func picksFollowTheLeagueIntoBowlWeek() {
        for week in 4...21 {
            #expect(CfbSeasonPhase.usesPostseasonBoard(sportId: "cfb", week: week, regularSeasonWeeks: 13) == (15...20).contains(week))
            #expect(!CfbSeasonPhase.usesPostseasonBoard(sportId: "nfl", week: week, regularSeasonWeeks: 18))
        }
    }

    @Test func weekTransitions() {
        #expect(CfbSeasonPhase.phase(week: 14, regularSeasonWeeks: 14) == .regularSeason)
        #expect(CfbSeasonPhase.phase(week: 15, regularSeasonWeeks: 14) == .conferenceChampionships)
        #expect(CfbSeasonPhase.phase(week: 16, regularSeasonWeeks: 14) == .bowlMania)
    }

    @Test func playoffHostBowlsAreExcludedAndReplaced() throws {
        var candidates = (1...16).map { CfbBowlCandidate(id: "m\($0)", name: "M \($0)", tier: .marquee, rank: $0, hostsCfpGame: $0 == 2) }
        candidates += (1...11).map { CfbBowlCandidate(id: "s\($0)", name: "S \($0)", tier: .sicko, rank: $0, hostsCfpGame: $0 == 4) }
        let board = try CfbPostseasonRules.selectBoard(from: candidates)
        #expect(board.count == 25)
        #expect(!board.contains(where: { $0.hostsCfpGame }))
        #expect(board.contains(where: { $0.id == "m16" }))
        #expect(board.contains(where: { $0.id == "s11" }))
    }

    @Test func bowlBankrollAndDeadHand() throws {
        let board = (1...25).map { CfbBowlCandidate(id: "b\($0)", name: "Bowl \($0)", tier: $0 <= 15 ? .marquee : .sicko, rank: $0 <= 15 ? $0 : $0 - 15, hostsCfpGame: false) }
        var allocation = Dictionary(uniqueKeysWithValues: board.map { ($0.id, 4) })
        try CfbPostseasonRules.validateAllocation(allocation, board: board)
        allocation["b1"] = 3
        #expect(throws: CfbPostseasonError.self) { try CfbPostseasonRules.validateAllocation(allocation, board: board) }
        #expect(CfbPostseasonRules.deadHandScore(raw: 60) == 90)
        #expect(CfbPostseasonRules.deadHandScore(raw: 59) == 30)
    }

    @Test func weeklyTotalPredictionOnlyResolvesCompleteCfpWindows() {
        let games = ["r1a", "r1b", "r1c"]
        let mike = ["r1a": 48, "r1b": 55, "r1c": 61]
        let actual = ["r1a": 52, "r1b": 49, "r1c": 58]
        #expect(CfbPostseasonRules.weeklyTotalPrediction(gameIds: games, predictions: mike) == 164)
        #expect(CfbPostseasonRules.weeklyTiebreakDistance(gameIds: games, predictions: mike, actualTotals: actual) == 5)
        #expect(CfbPostseasonRules.weeklyTotalPrediction(gameIds: games, predictions: ["r1a": 48]) == nil)
    }
}
