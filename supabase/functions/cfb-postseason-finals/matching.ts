type Competitor = { team: { location: string }; score: string };
type Competition = {
  status: { type: { completed: boolean; name: string } };
  competitors: Competitor[];
  notes?: { headline?: string }[];
};
export type FeedEvent = { date: string; season: { year: number; type: number }; competitions: Competition[] };
function school(team: string) {
  const key = team.toLowerCase().trim();
  const aliases: Record<string,string> = { "app state": "appalachian state", "miami (fl)": "miami" };
  return aliases[key] ?? key;
}
export function findFinal(events: FeedEvent[], year: number, first: string, second: string,
  game: { kickoff: string } | { round: string }) {
  if ([first,second].some(team => !team || team === "TBD") || school(first) === school(second)) return;
  const matches = events.flatMap(event => {
    if (event.season?.year !== year || event.season.type !== 3) return [];
    return event.competitions.flatMap(comp => {
      const status = comp.status?.type;
      if (!status?.completed || status.name !== "STATUS_FINAL" || comp.competitors?.length !== 2) return [];
      if ("kickoff" in game) {
        if (!(Math.abs(Date.parse(event.date) - Date.parse(game.kickoff)) <= 24 * 3600000)) return [];
      } else if (!comp.notes?.some(note => note.headline?.toLowerCase().includes("college football playoff " + game.round))) return [];
      const teams = [first,second].map(name => comp.competitors.find(row => school(row.team.location) === school(name)));
      if (teams.some(row => !row || !/^\d{1,3}$/.test(row.score))) return [];
      const [a,b] = teams.map(row => Number(row!.score));
      return a === b ? [] : [{first:a,second:b,winner:a>b ? first : second}];
    });
  });
  return matches.length === 1 ? matches[0] : undefined;
}
