"use client";

import { createClient } from "@/lib/supabase/client";
import Link from "next/link";
import { useEffect, useMemo, useState } from "react";
import { getSession } from "@/lib/league";
import { loadLeaguePlayers } from "@/lib/cloud";
import { loadFrozenPostseasonSnapshot } from "@/lib/postseason/cloud";
import {
  CFB_CFP_GAME_ORDER,
  cfpMatchups,
  loadCfbPostseasonSlate,
  loadCfbPostseasonResults,
  type CfbPostseasonResults,
  loadMyCfbPostseasonEntry,
  loadCfpKickoffs,
  saveMyCfbPostseasonEntry,
  type CfbPostseasonEntry,
  type CfbPostseasonSlate,
} from "@/lib/postseason/cfb-cloud";

import { bowlPoints, cfpPoints } from "@/lib/postseason/cfb-running-score";

type Tab = "bowls" | "cfp";

export default function CfbPostseasonPage() {
  const [slate, setSlate] = useState<CfbPostseasonSlate | null>(null);
  const [entry, setEntry] = useState<CfbPostseasonEntry | null>(null);
  const [tab, setTab] = useState<Tab>("bowls");
  const [picks, setPicks] = useState<Record<string, string>>({});
  const [lines, setLines] = useState<Record<string, string>>({});
  const [kickoffs, setKickoffs] = useState<Record<string, string>>({});
  const [cfpTimes, setCfpTimes] = useState<Record<string,string>>({});
  const [tier, setTier] = useState<"marquee" | "sicko">("marquee");
  const [now, setNow] = useState(Date.now);
  useEffect(() => {
    const refresh = () => setNow(Date.now());
    const timer = window.setInterval(refresh, 1000);
    window.addEventListener("focus", refresh);
    return () => { clearInterval(timer); window.removeEventListener("focus", refresh); };
  }, []);
  const [oddsError, setOddsError] = useState(false);
  const [cfpPicks, setCfpPicks] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [canOperate, setCanOperate] = useState(false);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    setCanOperate(!!getSession()?.isCommissioner);
    void Promise.all([loadCfbPostseasonSlate(), loadMyCfbPostseasonEntry()])
      .then(([nextSlate, nextEntry]) => {
        if (cancelled) return;
        setSlate(nextSlate);
        setEntry(nextEntry);
        setConfirmed(nextEntry?.bowlPicks || {});
        setSubmitted(!!nextEntry?.bowlLockedAt);
        setPicks(nextEntry?.bowlPicks || {});
        setCfpPicks(nextEntry?.cfpPicks || {});
      })
      .catch((cause) => setError(cause instanceof Error ? cause.message : "Could not load postseason."))
      .finally(() => !cancelled && setLoading(false));
    return () => { cancelled = true; };
  }, []);

  useEffect(() => {
    if (!slate) return;
    const controller = new AbortController();
    const season = slate.seasonKey;
    const refreshTimes = () => {
      void loadCfpKickoffs(season).then(times => {
        if (!controller.signal.aborted) setCfpTimes(times);
      }).catch(() => { if (!controller.signal.aborted) setCfpTimes({}); });
    };
    refreshTimes();
    const timer = window.setInterval(refreshTimes, 60000);
    window.addEventListener("focus", refreshTimes);
    async function loadLines() {
      if (!slate) return;
      const { data: result, error } = await createClient().rpc("cfb_bowl_line_labels", {
        p_league_id: slate.leagueId, p_season_key: slate.seasonKey,
      }).abortSignal(controller.signal);
      if (error) throw error;
      const schedule = await createClient().from("cfb_bowl_lines")
        .select("game_id,away,home,kickoff").eq("league_id", slate.leagueId)
        .eq("season_key", slate.seasonKey).abortSignal(controller.signal);
      if (schedule.error) throw schedule.error;
      if (!controller.signal.aborted) {
        setLines(result);
        setKickoffs(Object.fromEntries(schedule.data.filter(row => slate.bowlGames.some(game =>
          game.id === row.game_id && game.away === row.away && game.home === row.home
        )).map(row => [row.game_id, row.kickoff])));
      }
    }
    void loadLines().catch(() => { if (!controller.signal.aborted) setOddsError(true); });
    return () => { controller.abort(); clearInterval(timer); window.removeEventListener("focus", refreshTimes); };
  }, [slate]);

  const [results, setResults] = useState<CfbPostseasonResults | null>(null);
  const [resultsDelayed, setResultsDelayed] = useState(false);
  useEffect(() => {
    if (!slate) return;
    let active = true;
    let pending = false;
    const refresh = async () => {
      if (pending) return;
      pending = true;
      try {
        const next = await loadCfbPostseasonResults(slate.seasonKey);
        if (active) { setResults(next); setResultsDelayed(false); }
      } catch { if (active) setResultsDelayed(true); }
      finally { pending = false; }
    };
    void refresh();
    const timer = window.setInterval(refresh, 60000);
    window.addEventListener("focus", refresh);
    return () => { active = false; clearInterval(timer); window.removeEventListener("focus", refresh); };
  }, [slate]);

  const games = slate?.bowlGames.filter(game => game.tier === tier) ?? [];
  const [confirmed, setConfirmed] = useState<Record<string, string>>({});
  const [submitted, setSubmitted] = useState(false);
  const changes = Object.fromEntries((slate?.bowlGames ?? []).filter(game => Date.parse(kickoffs[game.id]) > now &&
    picks[game.id] && (!submitted || picks[game.id] !== confirmed[game.id])).map(game => [game.id, picks[game.id]]));
  async function confirmBowls() {
    if (!slate || busy) return;
    setBusy(true);
    setError(null);
    try {
      const { data, error } = await createClient().rpc("confirm_cfb_bowl_picks", {
        p_league_id: slate.leagueId, p_season_key: slate.seasonKey, p_changes: changes,
      });
      if (error) throw new Error(error.message);
      setConfirmed(data);
      setSubmitted(true);
      setPicks(data);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not save picks. Try again.");
    } finally { setBusy(false); }
  }
  // Never submit an unsaved selection after its kickoff. Official winners feed later rounds.
  const effective = useMemo(() => {
    const next = { ...cfpPicks };
    for (const id of CFB_CFP_GAME_ORDER) {
      if (Date.parse(cfpTimes[id]) > now && !results?.cfpResults[id]) continue;
      const prior = entry?.cfpPicks[id];
      if (prior) next[id] = prior;
      else delete next[id];
    }
    return next;
  }, [cfpPicks, cfpTimes, now, results, entry]);
  const cfpGames = cfpMatchups(slate?.cfpSeeds || [], { ...effective, ...results?.cfpResults });
  const dirty = CFB_CFP_GAME_ORDER.some(id => effective[id] !== entry?.cfpPicks[id]);

  function chooseCfp(gameId: string, team: string) {
    if (busy || team === "TBD" || !slate) return;
    setNotice(null);
    setError(null);
    const next = { ...effective, [gameId]: team };
    // Clear only predictions invalidated by this edit, preserving already-played picks.
    for (const id of CFB_CFP_GAME_ORDER) {
      if (!next[id] || results?.cfpResults[id] || !(Date.parse(cfpTimes[id]) > now)) continue;
      const match = cfpMatchups(slate.cfpSeeds, { ...next, ...results?.cfpResults })[id];
      if (cfpGames[id].includes(next[id]) && !match.includes(next[id])) delete next[id];
    }
    setCfpPicks(next);
  }

  async function persist() {
    if (!slate || busy || !dirty) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      if (getSession()?.leagueId !== slate.leagueId) throw new Error("League changed. Reload before saving.");
      const result = await saveMyCfbPostseasonEntry({
        cfpPicks: effective, seasonKey: slate.seasonKey, lockCfp: true,
      });
      if (!result.ok) throw new Error(result.error || "Save failed.");
      const refreshed = await loadMyCfbPostseasonEntry(slate.seasonKey);
      if (!refreshed || !refreshed.cfpLockedAt ||
          Object.keys(refreshed.cfpPicks).length !== Object.keys(effective).length ||
          Object.entries(effective).some(([id, team]) => refreshed.cfpPicks[id] !== team)) {
        throw new Error("Could not verify the saved bracket. Retry before leaving.");
      }
      setEntry(refreshed);
      setCfpPicks(refreshed.cfpPicks);
      setNotice("CFP picks saved.");
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Could not verify the save. Retry before leaving.");
    } finally { setBusy(false); }
  }

  if (loading) return <main className="mx-auto min-h-screen max-w-3xl p-6 text-sm text-muted">Opening postseason command…</main>;

  if (!slate && error) return <main className="p-6"><p role="alert">{error}</p><button onClick={() => window.location.reload()}>Retry</button></main>;

  if (!slate) {
    return (
      <main className="mx-auto min-h-screen w-full max-w-xl px-4 py-8">
        <p className="text-[10px] font-black uppercase tracking-[.2em] text-amber-300">CFB postseason</p>
        <h1 className="mt-1 text-3xl font-black">Selection is not final</h1>
        <p className="mt-3 text-sm leading-relaxed text-muted">The commissioner has not published the 25-bowl board and 12-team CFP field yet. This page will open for every league member from the same cloud slate.</p>
        {canOperate && <Link href="/postseason-ops" className="mt-6 flex min-h-12 items-center justify-center rounded-xl bg-amber-300 font-black text-black">Build Postseason Field</Link>}
        <Link href="/" className="mt-6 flex min-h-12 items-center justify-center rounded-xl border border-border font-bold">Return Home</Link>
      </main>
    );
  }

  return (
    <main className="mx-auto min-h-screen w-full max-w-4xl px-3 py-6 sm:px-4">
      <header className="rounded-2xl border border-amber-300/35 bg-amber-300/5 p-4">
        <p className="text-[9px] font-black uppercase tracking-[.2em] text-amber-300">CFB Phase III · Cloud certified</p>
        <h1 className="mt-1 text-3xl font-black">Postseason Command</h1>
        <p className="mt-2 text-xs text-muted">Pick the team that covers the listed spread. Each cover earns four points. A push earns zero. Spreads stay fixed. Each bowl and CFP pick can be changed until its own kickoff. Miss a game? You can still pick the rest.</p>
        <div className="mt-3 grid grid-cols-2 gap-2 text-center text-xs font-bold">
          <Link href="/championship" className="rounded-xl border border-primary/35 p-2 text-primary">Championship</Link>
          <Link href="/toilet-bowl" className="rounded-xl border border-toilet/35 p-2 text-toilet">Toilet Bowl</Link>
        </div>
        {canOperate && <Link href="/postseason-ops" className="mt-2 flex min-h-11 items-center justify-center rounded-xl bg-amber-300 font-black text-black">Commissioner Postseason Ops</Link>}
      </header>

      <LeagueScorecard key={`${slate.leagueId}:${slate.seasonKey}`} leagueId={slate.leagueId} seasonKey={Number(slate.seasonKey)} />

      <nav className="mt-4 grid grid-cols-2 gap-2" aria-label="Postseason pick sections">
        <button type="button" onClick={() => setTab("bowls")} className={`min-h-12 rounded-xl border text-sm font-black ${tab === "bowls" ? "border-amber-300 bg-amber-300 text-black" : "border-border"}`}>Bowl Board</button>
        <button type="button" onClick={() => setTab("cfp")} className={`min-h-12 rounded-xl border text-sm font-black ${tab === "cfp" ? "border-sky-300 bg-sky-300 text-sky-950" : "border-border"}`}>CFP Bracket ({Object.keys(entry?.cfpPicks ?? {}).length}/11)</button>
      </nav>

      {error && <p className="mt-4 rounded-xl border border-danger/40 bg-danger/10 p-3 text-sm text-danger">{error}</p>}


      {resultsDelayed && <p role="status">Score updates delayed. Retrying automatically.</p>}
      {tab === "bowls" && (
        <section className="mt-4 space-y-3">
          {results && <Score label={`Bowl points · ${Object.keys(results.bowlResults).length} of ${slate.bowlGames.length} final`}
            value={bowlPoints(confirmed,results.bowlResults,!!entry?.deadHand,Object.keys(results.bowlResults).length === slate.bowlGames.length)} />}
          {entry?.deadHand && <p className="text-xs text-muted">The Dead Hand multiplier applies after the last bowl.</p>}
          <nav aria-label="Bowl groups" className="grid grid-cols-2 gap-2">
            {(["marquee","sicko"] as const).map(group => <button key={group} type="button" aria-pressed={tier === group}
              onClick={() => setTier(group)} className={`min-h-12 rounded-xl border font-bold capitalize ${tier === group ? "border-primary text-primary" : "border-border"}`}>
              {group} ({slate.bowlGames.filter(game => game.tier === group).length})
            </button>)}
          </nav>
          {games.map((game, index) => {
            const kickoff = Date.parse(kickoffs[game.id]);
            const open = kickoff > now && !results?.bowlResults[game.id];
            const selected = open ? picks[game.id] : confirmed[game.id];
            return (
            <article key={game.id} className={`rounded-2xl border p-3 ${game.tier === "sicko" ? "border-lime-300/30 bg-lime-950/10" : "border-amber-300/25 bg-card"}`}>
              <div className="flex items-start justify-between gap-3">
                <div><p className="text-[8px] font-black uppercase tracking-wide text-muted">{game.tier === "sicko" ? `Sicko ${index + 1}` : `Marquee ${index + 1}`}</p><h2 className="text-sm font-black">{game.name}</h2></div>
                <span className="text-xs text-muted">{lines[game.id] || (oddsError ? "Odds unavailable" : "Line pending")}</span>
              </div>
              <GameChoices teams={[game.away,game.home]} selected={selected} busy={busy}
                kickoff={kickoff} now={now} final={!!results?.bowlResults[game.id]}
                choose={team => setPicks(current => ({ ...current, [game.id]: team }))} />
            {results?.bowlResults[game.id] && <p className="mt-2 text-sm font-bold">Final · {results.bowlResults[game.id] === "PUSH" ? "Push" : `${results.bowlResults[game.id]} covered`} · {confirmed[game.id] === results.bowlResults[game.id] ? "+4" : "0"} pts</p>}
            </article>
          );})}
          <div className="sticky bottom-3 rounded-xl border border-border bg-black p-3">
            {submitted && <p role="status" className="mb-2 text-sm text-primary">{Object.keys(confirmed).length} of {slate.bowlGames.length} saved across both groups · Picks locked at kickoff</p>}
            {error && <p role="alert" className="text-sm text-danger">{error}</p>}
            <button disabled={busy || !Object.keys(changes).length} onClick={() => void confirmBowls()}
              className="min-h-12 w-full rounded-xl bg-primary font-black text-black disabled:opacity-40">
              {busy ? "Saving…" : Object.keys(changes).length ? `Save ${Object.keys(changes).length} picks across both groups` : "No unsaved changes"}
            </button>
          </div>

        </section>
      )}

      {tab === "cfp" && (
        <section className="mt-4 space-y-4">
          {results && <Score label={`CFP points · ${Object.keys(results.cfpResults).length} of 11 final`}
            value={cfpPoints(entry?.cfpPicks ?? {},results.cfpResults)} />}
          {(["First Round", "Quarterfinals", "Semifinals", "National Championship"] as const).map((round, roundIndex) => {
            const ids = roundIndex === 0 ? CFB_CFP_GAME_ORDER.slice(0, 4) : roundIndex === 1 ? CFB_CFP_GAME_ORDER.slice(4, 8) : roundIndex === 2 ? CFB_CFP_GAME_ORDER.slice(8, 10) : CFB_CFP_GAME_ORDER.slice(10);
            return <div key={round}>
              <h2 className="mb-2 text-xs font-black uppercase tracking-[.16em] text-sky-300">{round}</h2>
              <div className="grid gap-3 sm:grid-cols-2">{ids.map(id => (
                <article key={id} className="rounded-xl border border-sky-300/25 bg-card p-3">
                  <GameChoices teams={cfpGames[id]} selected={effective[id]} busy={busy}
                    now={now} kickoff={Date.parse(cfpTimes[id])} final={!!results?.cfpResults[id]}
                    choose={team => chooseCfp(id,team)} />
                  {results?.cfpResults[id] && <p className="mt-2 text-xs">Final · {results.cfpResults[id]} won · +{cfpPoints(entry?.cfpPicks ?? {},{[id]:results.cfpResults[id]})} pts</p>}
                </article>
              ))}</div>
            </div>;
          })}
          {notice && <p role="status" className="text-primary">{notice}</p>}
          {error && <p role="alert" className="text-danger">{error}</p>}
          <div className="sticky bottom-3 z-20 rounded-xl border border-border bg-black p-3">
            <p className="mb-2 text-xs text-muted">{Object.keys(entry?.cfpPicks ?? {}).length}/11 saved · Missed games score zero. You can still pick later rounds.</p>
            <button type="button" disabled={busy || !dirty} onClick={() => void persist()}
              className="min-h-12 w-full rounded-xl bg-sky-300 font-black text-black disabled:opacity-50">
              {busy ? "Saving…" : dirty ? "Save CFP picks" : "No unsaved changes"}
            </button>
          </div>

        </section>
      )}
    </main>
  );
}

function GameChoices({ teams, selected, kickoff, now, final, busy, choose }: {
  teams: readonly string[]; selected?: string; kickoff: number; now: number;
  final: boolean; busy: boolean; choose: (team: string) => void;
}) {
  const [explain, setExplain] = useState(false);
  const locked = final || kickoff <= now;
  const pending = !Number.isFinite(kickoff) && !final;
  return <>
    <div className="mt-3 grid grid-cols-2 gap-2">
      {teams.map((team, side) => <button key={side} type="button"
        disabled={!locked && (pending || busy || team === "TBD")}
        aria-disabled={locked} aria-pressed={selected === team}
        onClick={() => {
          if (locked || kickoff <= Date.now()) { setExplain(true); return; }
          choose(team);
        }}
        className={`min-h-12 rounded-xl border px-2 text-left text-xs font-bold disabled:opacity-50 ${
          locked ? selected === team ? "border-gray-400 bg-gray-700 text-gray-200" : "border-gray-700 bg-gray-900 text-gray-400"
          : selected === team ? "border-primary bg-primary text-black" : "border-border"
        }`}>{selected === team && "✓ "}{team}</button>)}
    </div>
    {selected && !teams.includes(selected) && <p className="mt-2 text-xs">Your pick · {selected}{!locked && " · Choose a remaining team"}</p>}
    <p className="mt-2 text-xs text-muted">
      {Number.isFinite(kickoff) && new Date(kickoff).toLocaleString([], { month:"short",day:"numeric",hour:"numeric",minute:"2-digit",timeZoneName:"short" }) + " · "}
      {locked ? selected ? "Locked at kickoff" : "Missed · 0 points" : pending ? "Kickoff pending" : "Open"}
    </p>
    {explain && <p role="status" className="mt-1 text-sm text-gray-200">this game is locked due to kickoff</p>}
  </>;
}

function Score({ label, value }: { label: string; value: number }) {
  return <div className="rounded-2xl border border-primary/35 bg-primary/10 p-5 text-center"><p className="text-[9px] font-black uppercase tracking-wide text-primary">{label}</p><strong className="mt-1 block text-5xl">{value}</strong></div>;
}

type LeagueScoreRow = {
  user_id: string;
  bowl_score: number | null;
  cfp_score: number | null;
};

function LeagueScorecard({ leagueId, seasonKey }: { leagueId: string; seasonKey: number }) {
  const [rows, setRows] = useState<LeagueScoreRow[] | null>(null);
  const [names, setNames] = useState<Record<string, string>>({});
  const [delayed, setDelayed] = useState(false);
  const [category, setCategory] = useState<"bowl_score" | "cfp_score">("cfp_score");

  useEffect(() => {
    let active = true;
    let pending = false;
    const refresh = async () => {
      if (pending || getSession()?.leagueId !== leagueId) return;
      pending = true;
      try {
        const { data, error } = await createClient().rpc("get_cfb_postseason_scoreboard", {
          p_league_id: leagueId,
          p_season_key: seasonKey,
        });
        if (error || !Array.isArray(data)) throw new Error("Scoreboard unavailable");
        if (active && getSession()?.leagueId === leagueId) {
          setRows(data as LeagueScoreRow[]);
          setDelayed(false);
        }
      } catch {
        if (active) setDelayed(true);
      } finally {
        pending = false;
      }
    };
    void Promise.allSettled([
      loadLeaguePlayers("LeagueScorecard"),
      loadFrozenPostseasonSnapshot(String(seasonKey)),
    ]).then(([players, snapshot]) => {
      if (!active || getSession()?.leagueId !== leagueId) return;
      const savedNames: Record<string, string> = {};
      if (snapshot.status === "fulfilled") {
        for (const player of snapshot.value?.participants ?? []) savedNames[player.userId] = player.displayName;
      }
      if (players.status === "fulfilled") {
        for (const player of players.value) savedNames[player.id] = player.name;
      }
      setNames(savedNames);
    });
    void refresh();
    const timer = setInterval(refresh, 60_000);
    window.addEventListener("focus", refresh);
    return () => {
      active = false;
      clearInterval(timer);
      window.removeEventListener("focus", refresh);
    };
  }, [leagueId, seasonKey]);

  const sorted = [...(rows ?? [])].sort((a, b) =>
    (b[category] ?? -1) - (a[category] ?? -1)
     || (names[a.user_id] ?? "").localeCompare(names[b.user_id] ?? "")
  );
  const best = sorted[0]?.[category] ?? null;

  return (
    <section className="mt-4 rounded-2xl border border-border bg-card p-4" aria-labelledby="league-postseason-scores">
      <h2 id="league-postseason-scores" className="text-xl font-black">League postseason scorecard</h2>
      <p className="mt-1 text-sm text-muted">
        Running totals from final games. Bowl and CFP points are shown separately; this is not a bracket advancement result.
      </p>
      <div className="my-3 flex flex-wrap gap-x-4 gap-y-2 text-sm font-bold text-primary">
        <Link href="/board">Weekly scorecards</Link>
        <Link href="/standings">Regular-season standings</Link>
      </div>
      <div className="flex flex-wrap gap-2" aria-label="Sort scores">
        <button type="button" className="min-h-11 rounded-xl border px-3 aria-pressed:border-primary" aria-pressed={category === "cfp_score"} onClick={() => setCategory("cfp_score")}>Sort by CFP</button>
        <button type="button" className="min-h-11 rounded-xl border px-3 aria-pressed:border-primary" aria-pressed={category === "bowl_score"} onClick={() => setCategory("bowl_score")}>Sort by bowls</button>
      </div>
      {delayed && <p className="mt-3 text-sm text-muted" role="status">{rows ? "Score updates delayed. Showing the last available totals." : "Scores are temporarily unavailable. Retrying automatically."}</p>}
      {!rows && !delayed && <p className="mt-3 text-sm text-muted" role="status">Loading league scores…</p>}
      {rows?.length === 0 && <p className="mt-3 text-sm text-muted">No league entries have posted yet.</p>}
      {sorted.length > 0 && (
        <table className="mt-3 w-full text-sm">
          <thead><tr className="text-muted"><th scope="col" className="text-left">Player</th><th scope="col" className="text-right">Bowls</th><th scope="col" className="text-right">CFP</th></tr></thead>
          <tbody>
            {sorted.map((row) => (
              <tr key={row.user_id} className="border-t border-border">
                <th scope="row" className="py-2 pr-2 text-left">
                  {names[row.user_id] || "League player"}
                  {best !== null && best > 0 && row[category] === best && <span className="ml-2 text-xs text-primary">{sorted.filter((other) => other[category] === best).length > 1 ? "Tied lead" : "Leading"}</span>}
                </th>
                <td className="text-right tabular-nums">{row.bowl_score ?? "—"}</td>
                <td className="text-right tabular-nums">{row.cfp_score ?? "—"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </section>
  );
}
