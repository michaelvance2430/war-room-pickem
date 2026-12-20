"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import LeaguePostseasonScorecard from "@/components/LeaguePostseasonScorecard";
import { loadLeagueStandings } from "@/lib/cloud";
import { getLeague, getSession } from "@/lib/league";
import { listBracketScoredWeekNumbers } from "@/lib/postseason/cloud";
import { canonicalSeasonYear } from "@/lib/postseason/season-identity";
import { weekTitle } from "@/lib/dates";
type Player = Awaited<ReturnType<typeof loadLeagueStandings>>[number];

export default function ScorecardPage() {
  const [league, setLeague] = useState<{ id: string; sport: string | null } | null>(null);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    const id = getSession()?.leagueId;
    if (id) setLeague({ id, sport: getLeague()?.sportId ?? null });
    setLoaded(true);
  }, []);

  if (!loaded) return <main className="p-5" role="status">Opening scorecards…</main>;
  if (!league) return <main className="p-5"><Link href="/login">Sign in</Link> to view your league scorecards.</main>;
  return <LeagueScorecardPage key={league.id} leagueId={league.id} sport={league.sport} />;
}

function LeagueScorecardPage({ leagueId, sport }: { leagueId: string; sport: string | null }) {
  const [players, setPlayers] = useState<Player[] | null>(null);
  const [weeks, setWeeks] = useState<number[] | null>(null);
  const [week, setWeek] = useState<number | null>(null);
  const [retry, setRetry] = useState(0);
  const [error, setError] = useState(false);
  const year = canonicalSeasonYear();

  useEffect(() => {
    let active = true;
    setError(false);
    void Promise.allSettled([loadLeagueStandings(), listBracketScoredWeekNumbers()])
      .then(([roster, scored]) => {
        if (!active || getSession()?.leagueId !== leagueId) return;
        if (roster.status === "fulfilled" && roster.value.length) setPlayers(roster.value);
        if (scored.status === "fulfilled") {
          const available = [...new Set(scored.value)].sort((a, b) => b - a);
          setWeeks(available);
          setWeek((previous) => previous != null && available.includes(previous) ? previous : available[0] ?? null);
        }
        if (roster.status === "rejected" || !roster.value.length || scored.status === "rejected") setError(true);
      });
    return () => { active = false; };
  }, [leagueId, retry]);

  return (
    <main className="mx-auto min-h-screen max-w-2xl space-y-5 px-4 py-6">
      <header>
        <Link href="/standings" className="text-sm font-bold text-primary">Back to standings</Link>
        <h1 className="mt-1 text-3xl font-black">League scorecards</h1>
      </header>
      {error && <p role="status" className="text-sm">Some scores couldn’t load. <button type="button" className="min-h-11 font-bold text-primary" onClick={() => setRetry((n) => n + 1)}>Retry</button></p>}
      {(sport === "cfb" || sport === null) && <>
        <LeaguePostseasonScorecard leagueId={leagueId} seasonKey={year} />
        <nav className="flex flex-wrap gap-x-4 text-sm font-bold text-primary" aria-label="League brackets">
          <Link href="/championship">Championship bracket</Link>
          <Link href="/toilet-bowl">Toilet Bowl bracket</Link>
        </nav>
      </>}
      <section className="rounded-2xl border border-border bg-card p-4" aria-labelledby="weekly-scorecard">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 id="weekly-scorecard" className="text-xl font-black">Weekly scores</h2>
          {weeks && weeks.length > 0 && week !== null && (
            <select className="min-h-11 rounded-xl border border-border bg-card px-3 text-sm" aria-label="Scored week" value={week} onChange={(event) => setWeek(Number(event.currentTarget.value))}>
              {weeks.map((number) => <option value={number} key={number}>{weekTitle(number)}</option>)}
            </select>
          )}
        </div>
        {weeks?.length === 0 && <p className="mt-2 text-sm text-muted">No finalized weekly scorecards are available yet.</p>}
        {weeks === null && !error && <p className="mt-2 text-sm text-muted" role="status">Loading scored weeks…</p>}
        {week !== null && players && <>
          <p className="mt-2 text-sm text-muted">Final scores for this week only.</p>
          <ScoreTable key={week} players={players} score={(player) => player.weeklyPoints[week] ?? null} />
          <Link href={`/board?week=${week}`} className="mt-3 inline-flex min-h-11 items-center text-sm font-bold text-primary">View game breakdown</Link>
        </>}
      </section>
      <section className="rounded-2xl border border-border bg-card p-4" aria-labelledby="regular-season-standings">
        <h2 id="regular-season-standings" className="text-xl font-black">Regular-season standings</h2>
        <p className="mt-1 text-sm text-muted">Saved league standings, separate from Bowl and CFP points.</p>
        {players ? <ScoreTable players={players} score={(player) => player.totalPoints} /> : !error && <p className="mt-2 text-sm text-muted" role="status">Loading standings…</p>}
      </section>
    </main>
  );
}

function ScoreTable({ players, score }: { players: Player[]; score: (player: Player) => number | null }) {
  const [expanded, setExpanded] = useState(false);
  const rows = players.map((player) => ({ player, points: score(player) })).sort((a, b) =>
    (b.points ?? -Infinity) - (a.points ?? -Infinity) || a.player.name.localeCompare(b.player.name)
  );
  if (!rows.length) return <p className="mt-2 text-sm text-muted">No player scores are available.</p>;
  const high = rows[0].points;
  return (
    <>
    <table className="mt-3 w-full text-sm">
      <thead><tr className="text-muted"><th scope="col" className="text-left">Player</th><th scope="col" className="text-right">Points</th></tr></thead>
      <tbody>
        {(expanded ? rows : rows.slice(0, 6)).map(({player, points}) => <tr key={player.userId} className="border-t border-border">
          <th scope="row" className="py-2 pr-2 text-left">{player.name}{high !== null && high > 0 && points === high && <span className="ml-2 text-xs text-primary">Top score</span>}</th>
          <td className="text-right tabular-nums">{points ?? "—"}</td>
        </tr>)}
      </tbody>
    </table>
    {rows.length > 6 && <button type="button" className="mt-1 min-h-11 text-sm font-bold text-primary" aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>{expanded ? "Show fewer" : "Show all " + rows.length + " players"}</button>}
    </>
  );
}
