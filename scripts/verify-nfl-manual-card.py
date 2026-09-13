#!/usr/bin/env python3
"""Exercise the actual Swift manual-card policy without launching the app."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
source = (root / "native-ios/WarRoom/NflExperience.swift").read_text()
policy = source[source.index("enum NFLManualCardPolicy {"):]
tests = r'''
let now = Date(timeIntervalSince1970: 1000)
let window = DateInterval(start: Date(timeIntervalSince1970: 2000), end: Date(timeIntervalSince1970: 3000))
let names = Set((0..<62).map { "Team\($0)" })
let valid = (0..<5).map { NFLManualCardPolicy.Entry(away: "Team\($0*2)", home: "Team\($0*2+1)", spread: 3.5, kickoff: Date(timeIntervalSince1970: 2500)) }
func issue(_ entries: [NFLManualCardPolicy.Entry], source: String = "Verified book", verified: Bool = true, window w: DateInterval? = window) -> String? {
    NFLManualCardPolicy.issue(entries: entries, source: source, verified: verified, window: w, validTeams: names, now: now)
}
precondition(issue(valid) == nil)
for count in [21, 30, 31] {
    let games = (0..<count).map { NFLManualCardPolicy.Entry(away: "Team\($0*2)", home: "Team\($0*2+1)", spread: 3.5, kickoff: Date(timeIntervalSince1970: 2500)) }
    precondition((issue(games) == nil) == (count <= 30))
}
precondition(issue(Array(valid.prefix(4))) != nil)
precondition(issue(valid, source: "  ") != nil)
precondition(issue(valid, verified: false) != nil)
precondition(issue(valid, window: nil) != nil)
for spread: Double in [0, -3.5, 3, 3.25, .infinity, .nan] {
    var games = valid
    games[0] = .init(away: "Team0", home: "Team1", spread: spread, kickoff: Date(timeIntervalSince1970: 2500))
    precondition(issue(games) != nil)
}
for time: Double in [999, 1000, 1999, 3000, 3001] {
    var games = valid
    games[0] = .init(away: "Team0", home: "Team1", spread: 3.5, kickoff: Date(timeIntervalSince1970: time))
    precondition(issue(games) != nil)
}
var duplicate = valid
duplicate[1] = .init(away: "Team0", home: "Team3", spread: 3.5, kickoff: Date(timeIntervalSince1970: 2500))
precondition(issue(duplicate) != nil)
duplicate[0] = .init(away: "Team0", home: "Team0", spread: 3.5, kickoff: Date(timeIntervalSince1970: 2500))
precondition(issue(duplicate) != nil)
var unknown = valid
unknown[0] = .init(away: "Unknown", home: "Team1", spread: 3.5, kickoff: Date(timeIntervalSince1970: 2500))
precondition(issue(unknown) != nil)
print("PASS: valid 5/21/30-game cards, 4/31 rejected; missing source/verification/calendar; invalid spreads; kickoff boundaries; duplicate and unknown teams")
'''
with tempfile.TemporaryDirectory() as directory:
    fixture = Path(directory) / "main.swift"
    fixture.write_text("import Foundation\n" + policy + "\n" + tests)
    subprocess.run(["swift", "-module-cache-path", directory + "/cache", str(fixture)], check=True)
