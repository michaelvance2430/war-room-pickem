import Foundation

struct PostseasonTime: Decodable, Sendable {
    let game_id: String
    let kickoff: String
    let away: String?
    let home: String?
    var date: Date? {
        let parser = ISO8601DateFormatter()
        if let value = parser.date(from: kickoff) { return value }
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser.date(from: kickoff)
    }
}

struct PostseasonSync: Sendable {
    static let rounds = [["r1a","r1b","r1c","r1d"],["q1","q2","q3","q4"],["s1","s2"],["final"]]
    static func year(_ date: Date = Date()) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.component(.year, from: date) - (calendar.component(.month, from: date) < 7 ? 1 : 0)
    }
    var games: [CfbBowlGame] = []
    var seeds: [String] = []
    var bowls: [String:String] = [:]
    var bracket: [String:String] = [:]
    var covers: [String:String] = [:]
    var winners: [String:String] = [:]
    var lines: [String:String] = [:]
    var times: [String:Date] = [:]
    var finalBowlScore: Int?
    var finalCfpScore: Int?
    func locked(_ id: String, at date: Date) -> Bool {
        covers[id] != nil || winners[id] != nil || (times[id].map { $0 <= date } ?? false)
    }
    func teams(_ id: String) -> [String] {
        guard seeds.count == 12 else { return [] }
        func advance(_ key: String) -> String { winners[key] ?? bracket[key] ?? "TBD" }
        switch id {
        case "r1a": return [seeds[4],seeds[11]]
        case "r1b": return [seeds[7],seeds[8]]
        case "r1c": return [seeds[6],seeds[9]]
        case "r1d": return [seeds[5],seeds[10]]
        case "q1": return [seeds[3],advance("r1a")]
        case "q2": return [seeds[0],advance("r1b")]
        case "q3": return [seeds[1],advance("r1c")]
        case "q4": return [seeds[2],advance("r1d")]
        case "s1": return [advance("q1"),advance("q2")]
        case "s2": return [advance("q3"),advance("q4")]
        case "final": return [advance("s1"),advance("s2")]
        default: return []
        }
    }
    func edited(_ id: String, team: String, at now: Date) -> [String:String]? {
        guard times[id] != nil, !locked(id,at:now), team != "TBD", teams(id).contains(team) else { return nil }
        var next = self
        next.bracket[id] = team
        for key in Self.rounds.joined() {
            guard let pick = next.bracket[key], !locked(key,at:now), teams(key).contains(pick) else { continue }
            if !next.teams(key).contains(pick) { next.bracket[key] = nil }
        }
        return next.bracket
    }
    func remaining(at date: Date) -> Int {
        let bowlsLeft = games.filter { !locked($0.id,at:date) && ![$0.home,$0.away].contains(bowls[$0.id] ?? "") }.count
        return bowlsLeft + Self.rounds.joined().filter { !locked($0,at:date) && !teams($0).contains(bracket[$0] ?? "") }.count
    }
    var bowlPoints: Int { finalBowlScore ?? covers.filter { $0.value != "PUSH" && bowls[$0.key] == $0.value }.count * 4 }
    var cfpPoints: Int {
        if let finalCfpScore { return finalCfpScore }
        var points = 0
        for (index, round) in Self.rounds.enumerated() {
            for id in round where winners[id] != nil && winners[id] == bracket[id] {
                points += CfbPostseasonRules.cfpPoints(round: index)
            }
        }
        return points
    }
}
