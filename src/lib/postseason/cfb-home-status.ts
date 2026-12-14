type Game = { id: string; away: string; home: string };
type Entry = {
  bowlPicks: Record<string,string>;
  bowlLockedAt: string | null;
  cfpLockedAt: string | null;
  cfpPicks: Record<string,string>;
};
export function postseasonStatus(games: Game[], entry: Entry | null, ids: readonly string[],
  kickoffs: Record<string,string>, now: number) {
  const locked = !!entry?.cfpLockedAt && ids.length === 11 && ids.every(id => !!entry.cfpPicks[id]);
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
  const done = locked && games.length === 25 && saved + missed === games.length;
  const action = [
    open ? `Pick ${open} more bowl ${open === 1 ? "game" : "games"}` : "",
    !locked ? "Lock your CFP bracket" : "",
  ].filter(Boolean).join(" · ");
  return { done, saved, missed, locked, pending, action };
}
