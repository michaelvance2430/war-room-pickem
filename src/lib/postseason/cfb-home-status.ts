type Game = { id: string; away: string; home: string };
type Entry = {
  bowlPicks: Record<string,string>;
  bowlLockedAt: string | null;
  cfpLockedAt: string | null;
  cfpPicks: Record<string,string>;
};
export function postseasonStatus(games: Game[], entry: Entry | null, ids: readonly string[],
  kickoffs: Record<string,string>, now: number, cfpTimes: Record<string,string> = {},
  winners: Record<string,string> = {}, matchups: Record<string,readonly string[]> = {}) {
  let cfpSaved = 0, cfpMissed = 0, eliminated = 0;
  for (const id of ids) {
    const pick = entry?.cfpLockedAt && entry.cfpPicks[id];
    const started = !!winners[id] || Date.parse(cfpTimes[id]) <= now;
    if (pick) {
      cfpSaved++;
      if (!started && matchups[id] && !matchups[id].includes(pick)) eliminated++;
    } else if (started) cfpMissed++;
  }
  const complete = ids.length === 11 && cfpSaved + cfpMissed === 11 && eliminated === 0;
  let saved = 0, missed = 0, open = 0, pending = 0;
  for (const game of games) {
    const team = entry?.bowlPicks[game.id];
    if (entry?.bowlLockedAt && (team === game.away || team === game.home)) saved++;
    else {
      const kickoff = Date.parse(kickoffs[game.id]);
      if (!Number.isFinite(kickoff)) pending++;
      else if (kickoff <= now) missed++;
      else open++;
    }
  }
  const done = complete && games.length === 25 && saved + missed === games.length;
  const action = [
    open ? `Pick ${open} more bowl ${open === 1 ? "game" : "games"}` : "",
    eliminated ? "Update eliminated CFP picks" : !complete ? "Finish your CFP picks" : "",
  ].filter(Boolean).join(" · ");
  return { done, saved, missed, cfpSaved, cfpMissed, pending, action };
}
