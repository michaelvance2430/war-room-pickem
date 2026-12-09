import { getFbsCanonicalName } from "../fbs-teams";
import type { Game } from "../types.ts";

type BowlMatchup = { id: string; away: string; home: string };

export function matchBowlOdds(bowls: BowlMatchup[], games: Game[]) {
  const school = (name: string) => (getFbsCanonicalName(name) || name.trim()).toLowerCase();
  const events = games.filter(game => Number.isFinite(game.spread) && game.bookmaker)
    .map(game => ({ game, home: school(game.homeTeam), away: school(game.awayTeam) }));
  const lines: Record<string, { label: string; homeSpread: number; event: Game }> = {};
  for (const bowl of bowls) {
    const home = school(bowl.home);
    const away = school(bowl.away);
    if (!home || !away || home === away) continue;
    const matches = events.filter(event =>
      (event.home === home && event.away === away) || (event.home === away && event.away === home));
    if (matches.length !== 1) continue;
    const event = matches[0];
    const spread = event.home === home ? event.game.spread : -event.game.spread;
    const label = spread === 0 ? "Pick’em" : (spread < 0 ? bowl.home : bowl.away) + " -" + Math.abs(spread);
    lines[bowl.id] = { label: label + " · " + event.game.bookmaker, homeSpread: spread, event: event.game };
  }
  return lines;
}
