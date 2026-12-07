import SwiftUI
import os

enum SeasonCardBuildGate {
    static let eastern = TimeZone(identifier: "America/New_York")!
    private struct AuthorityState: Sendable {
        var bySport: [String: SportSeasonWindow] = [:]
        var completedLookups: Set<String> = []
        var cardByKey: [String: SportCardWindow] = [:]
        var completedCardLookups: Set<String> = []
    }
    private static let authorityState = OSAllocatedUnfairLock(initialState: AuthorityState())

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date? {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = eastern
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        return components.date
    }

    static func recordServerAuthority(_ window: SportSeasonWindow?, sportId: String) {
        let normalized = SportIdentity(sportId).sportId
        authorityState.withLock { state in
            state.completedLookups.insert(normalized)
            state.bySport[normalized] = window
        }
    }

    static func recordServerFailure(sportId: String) {
        let normalized = SportIdentity(sportId).sportId
        authorityState.withLock { state in
            state.completedLookups.remove(normalized)
            state.bySport.removeValue(forKey: normalized)
        }
    }

    static func recordServerCardAuthority(_ window: SportCardWindow?, sportId: String, week: Int) {
        let key = cardKey(sportId: sportId, week: week)
        authorityState.withLock { state in
            state.completedCardLookups.insert(key)
            state.cardByKey[key] = window
        }
    }

    static func recordServerCardFailure(sportId: String, week: Int) {
        let key = cardKey(sportId: sportId, week: week)
        authorityState.withLock { state in
            state.completedCardLookups.remove(key)
            state.cardByKey.removeValue(forKey: key)
        }
    }

    static func firstScheduledDay(sportId: String, week: Int) -> Date? {
        let normalized = SportIdentity(sportId).sportId
        let cardAuthority = serverCardAuthority(sportId: normalized, week: week)
        if cardAuthority.lookupCompleted {
            return footballKickoffDate(cardAuthority.window?.firstGameAt)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        switch normalized {
        case "cfb":
            let fixed: [Int: Date?] = [
                0: date(2026, 8, 27), 1: date(2026, 9, 3),
                15: date(2026, 12, 18), 16: date(2026, 12, 31),
                17: date(2027, 1, 8), 18: date(2027, 1, 18),
            ]
            if let value = fixed[week] { return value }
            guard (2...14).contains(week), let weekTwo = date(2026, 9, 8) else { return nil }
            return calendar.date(byAdding: .day, value: (week - 2) * 7, to: weekTwo)
        case "nfl":
            let fixed: [Int: Date?] = [
                19: date(2027, 1, 16), 20: date(2027, 1, 23),
                21: date(2027, 1, 31), 22: date(2027, 2, 14),
            ]
            if let value = fixed[week] { return value }
            guard (1...18).contains(week), let weekOne = date(2026, 9, 10) else { return nil }
            return calendar.date(byAdding: .day, value: (week - 1) * 7, to: weekOne)
        case "cbb", "ncaam", "ncaaw":
            guard week >= 1, let windowOne = date(2026, 11, 2) else { return nil }
            return calendar.date(byAdding: .day, value: (week - 1) * 7, to: windowOne)
        default:
            return nil
        }
    }

    static func unlockDate(sportId: String, week: Int) -> Date? {
        guard let start = firstScheduledDay(sportId: sportId, week: week) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        return calendar.date(byAdding: .day, value: -7, to: start)
    }

    static func allowsBuild(sportId: String, week: Int, at date: Date = Date()) -> Bool {
        let normalized = SportIdentity(sportId).sportId
        let authority = serverCardAuthority(sportId: normalized, week: week)
        if authority.lookupCompleted, authority.window == nil {
            return false
        }
        // Football callers pass the league’s current week. Bowl selection opens on phase advance.
        if normalized == "cfb" && week == 15 { return true }
        guard let unlock = unlockDate(sportId: sportId, week: week) else { return false }
        return date >= unlock
    }

    static func lockedMessage(sportId: String, week: Int) -> String {
        let normalized = SportIdentity(sportId).sportId
        let authority = serverCardAuthority(sportId: normalized, week: week)
        if authority.lookupCompleted, authority.window == nil {
            return "SEASON DATE PENDING · ODDS DESK STAYS LOCKED"
        }
        guard let unlock = unlockDate(sportId: sportId, week: week) else {
            return "Card building is unavailable for this sport."
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = eastern
        formatter.dateFormat = "MMM d, yyyy"
        let estimateMarker = authority.window?.isEstimated == true ? "~ " : ""
        return "PAGE OPENS \(estimateMarker)\(formatter.string(from: unlock).uppercased()) · 7 DAYS BEFORE WEEK \(week)'S FIRST GAME"
    }

    private static func serverAuthority(for sportId: String) -> (lookupCompleted: Bool, window: SportSeasonWindow?) {
        authorityState.withLock { state in
            (state.completedLookups.contains(sportId), state.bySport[sportId])
        }
    }

    private static func serverCardAuthority(sportId: String, week: Int) -> (lookupCompleted: Bool, window: SportCardWindow?) {
        let key = cardKey(sportId: sportId, week: week)
        return authorityState.withLock { state in
            (state.completedCardLookups.contains(key), state.cardByKey[key])
        }
    }

    private static func cardKey(sportId: String, week: Int) -> String {
        "\(SportIdentity(sportId).sportId):\(week)"
    }
}

enum LeagueWeekPolicy {
    static func currentWeek(sportId: String, at date: Date = Date()) -> Int {
        let identity = SportIdentity(sportId)
        let lastRegularWeek = identity.isNFL ? 18 : (identity.isFieldhouse ? 18 : 14)
        return stride(from: lastRegularWeek, through: identity.openingWeek, by: -1)
            .first { week in
                guard let start = SeasonCardBuildGate.firstScheduledDay(sportId: identity.sportId, week: week) else { return false }
                return start <= date
            } ?? identity.openingWeek
    }
}

enum CfbWeekTimeline {
    /// ESPN's 2026 regular-season week buckets roll Tuesday through Monday.
    /// Week 2 begins Tuesday, September 8; Week 14 contains conference titles.
    static func espnWeek(week: Int, weekTwoTuesday: Date, calendar: Calendar = .current) -> (start: Date, end: Date)? {
        guard (2...14).contains(week),
              let start = calendar.date(byAdding: .day, value: (week - 2) * 7, to: weekTwoTuesday),
              let end = calendar.date(byAdding: .day, value: 6, to: start) else { return nil }
        return (start, end)
    }
}

struct RivalryMatchup: Equatable {
    let name: String
    let glyph: String
}

/// The commissioner sees these as red-lit games during ESPN Week 13. The
/// match uses team names rather than feed IDs because sportsbooks use several
/// ID systems, while the published card stores the durable rivalry flag.
enum RivalryMatchupCatalog {
    private struct Pair {
        let first: [String]
        let second: [String]
        let rivalry: RivalryMatchup
    }

    private static let pairs: [Pair] = [
        .init(first: ["alabama"], second: ["auburn"], rivalry: .init(name: "Iron Bowl", glyph: "🪓")),
        .init(first: ["michigan"], second: ["ohio state"], rivalry: .init(name: "The Game", glyph: "🧤")),
        .init(first: ["florida"], second: ["florida state"], rivalry: .init(name: "Sunshine Showdown", glyph: "🐊")),
        .init(first: ["georgia"], second: ["georgia tech"], rivalry: .init(name: "Clean, Old-Fashioned Hate", glyph: "🐝")),
        .init(first: ["clemson"], second: ["south carolina"], rivalry: .init(name: "Palmetto Bowl", glyph: "🌴")),
        .init(first: ["louisville"], second: ["kentucky"], rivalry: .init(name: "Governor's Cup", glyph: "🥃")),
        .init(first: ["ole miss", "mississippi rebels"], second: ["mississippi state"], rivalry: .init(name: "Egg Bowl", glyph: "🥚")),
        .init(first: ["texas"], second: ["texas a&m", "texas am"], rivalry: .init(name: "Lone Star Showdown", glyph: "🤠")),
        .init(first: ["iowa"], second: ["nebraska"], rivalry: .init(name: "Heroes Game", glyph: "🌽")),
        .init(first: ["north carolina", "unc"], second: ["nc state", "north carolina state"], rivalry: .init(name: "Carolina Grudge", glyph: "🐏")),
        .init(first: ["virginia"], second: ["virginia tech"], rivalry: .init(name: "Commonwealth Cup", glyph: "⚔️")),
        .init(first: ["arizona"], second: ["arizona state"], rivalry: .init(name: "Territorial Cup", glyph: "🌵")),
        .init(first: ["tennessee"], second: ["vanderbilt"], rivalry: .init(name: "Tennessee Hate Week", glyph: "🎻")),
        .init(first: ["kansas"], second: ["kansas state"], rivalry: .init(name: "Sunflower Showdown", glyph: "🌻")),
        .init(first: ["washington"], second: ["washington state"], rivalry: .init(name: "Apple Cup", glyph: "🍎")),
        .init(first: ["oregon"], second: ["oregon state"], rivalry: .init(name: "Oregon Rivalry", glyph: "🦆")),
        .init(first: ["usc", "southern california"], second: ["ucla"], rivalry: .init(name: "Victory Bell", glyph: "🔔")),
        .init(first: ["notre dame"], second: ["usc", "southern california"], rivalry: .init(name: "Jeweled Shillelagh", glyph: "☘️"))
    ]

    static func match(away: String, home: String) -> RivalryMatchup? {
        let away = normalized(away)
        let home = normalized(home)
        return pairs.first { pair in
            (matches(away, aliases: pair.first) && matches(home, aliases: pair.second))
            || (matches(home, aliases: pair.first) && matches(away, aliases: pair.second))
        }?.rivalry
    }

    private static func matches(_ team: String, aliases: [String]) -> Bool {
        aliases.contains { team == $0 || team.hasSuffix(" \($0)") || team.hasPrefix("\($0) ") }
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: "&", with: "and")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

enum RivalryWeekCheevoPolicy {
    static func codes(cardCompleted: Bool, hitSeasons: Int, bestBetHitSeasons: Int) -> Set<String> {
        var codes: Set<String> = []
        if cardCompleted { codes.insert("hate_week_roll_call") }
        if hitSeasons >= 1 { codes.insert("rivalry_week") }
        if hitSeasons >= 2 { codes.insert("grudge_veteran") }
        if hitSeasons >= 3 && bestBetHitSeasons >= 1 { codes.insert("dynasty_of_spite") }
        return codes
    }
}

/// The vocabulary and visual grammar for one football desk. Keeping these
/// decisions together prevents a shared screen from quietly falling back to
/// college language when it is opened from an NFL league.
struct SportIdentity {
    let sportId: String

    init(_ sportId: String?) {
        let normalized = sportId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "cfb"
        self.sportId = normalized.isEmpty ? "cfb" : normalized
    }

    var isNFL: Bool { sportId == "nfl" }
    var isFieldhouse: Bool { ["cbb", "ncaam", "ncaaw"].contains(sportId) }
    var isNCAAW: Bool { sportId == "ncaaw" }
    var accent: Color {
        if isNCAAW { return Color(red: 0.25, green: 0.92, blue: 0.86) }
        if isFieldhouse { return .orange }
        return isNFL ? .cyan : .yellow
    }
    var secondaryAccent: Color {
        if isNCAAW { return Color(red: 0.84, green: 0.32, blue: 1.0) }
        if isFieldhouse { return Color(red: 1.0, green: 0.32, blue: 0.08) }
        return isNFL ? .blue : .green
    }
    var gameDay: String { isFieldhouse ? "MONDAY–SUNDAY" : (isNFL ? "SUNDAY" : "SATURDAY") }
    var openingWeek: Int { isFieldhouse || isNFL ? 1 : 0 }

    var boardKicker: String { isNFL ? "SUNDAY INTELLIGENCE" : "DECLASSIFIED" }
    var boardTitle: String { isNFL ? "THE SUNDAY BOARD" : "THE BOARD" }
    var boardDetail: String { isNFL ? "KICKOFF HIT. EVERY PRO CARD IS NOW EVIDENCE." : "KICKOFF HIT. EVERY CARD IS NOW EVIDENCE." }
    var standingsKicker: String { isNFL ? "SUNDAY POWER INDEX" : "PERMANENT RECORD" }
    var standingsTitle: String { isNFL ? "THE LEAGUE\nTABLE" : "HALL OF\nRECKONING" }
    var standingsDetail: String { isNFL ? "18 WEEKS. NO COMMITTEE. JUST RECEIPTS." : "GLORY ABOVE. EXCUSES BELOW." }
    var untestedCampaign: String { isNFL ? "PREGAME · WEEK 1 REPUTATION UNTESTED" : "PRESEASON · REPUTATION CURRENTLY UNTESTED" }
    var emptyCabinet: String { isNFL ? "PREGAME. THE SUNDAY DESK IS WATCHING." : "PRESEASON. THE CABINET IS JUDGING YOU." }

    func divisionLabel(_ division: String?) -> String {
        let stored = division?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "north"
        switch sportId {
        case "nfl":
            switch stored {
            case "south": return "AFC WEST"
            case "east": return "NFC EAST"
            case "west": return "NFC WEST"
            default: return "AFC EAST"
            }
        case "cbb", "ncaam", "ncaaw":
            switch stored {
            case "south": return "SOUTH"
            case "east": return "EAST"
            case "west": return "WEST"
            default: return "MIDWEST"
            }
        case "cfb":
            switch stored {
            case "south": return "BIG TEN"
            case "east": return "ACC"
            case "west": return "BIG 12"
            default: return "SEC"
            }
        default:
            return stored.uppercased()
        }
    }

    func cheevoTitle(code: String, fallback: String) -> String {
        guard isNFL else { return fallback }
        switch code {
        case "saturday_starter": return "Sunday Starter"
        case "perfect_saturday": return "Perfect Sunday"
        case "six_pack_saturday": return "Six-Pack Sunday"
        case "full_conference": return "Full Slate"
        default: return fallback
        }
    }

    func localizedCheevoCopy(_ text: String) -> String {
        guard isNFL else { return text }
        return text
            .replacingOccurrences(of: "Saturdays", with: "Sundays")
            .replacingOccurrences(of: "Saturday", with: "Sunday")
            .replacingOccurrences(of: "conference", with: "league")
            .replacingOccurrences(of: "Conference", with: "League")
            .replacingOccurrences(of: "campus", with: "stadium")
            .replacingOccurrences(of: "College", with: "Pro")
            .replacingOccurrences(of: "college", with: "pro")
    }
}
