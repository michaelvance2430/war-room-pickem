"use client";
import Link from "next/link";
import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { getSession } from "@/lib/league";
import { loadLeaguePlayers } from "@/lib/cloud";
import { loadFrozenPostseasonSnapshot } from "@/lib/postseason/cloud";

type LeagueScoreRow = {
  user_id: string;
  bowl_score: number | null;
  cfp_score: number | null;
  postseason_total: number;
};

export default function LeagueScorecard({ leagueId, seasonKey }: { leagueId: string; seasonKey: number }) {
  const [rows, setRows] = useState<LeagueScoreRow[] | null>(null);
  const [names, setNames] = useState<Record<string, string>>({});
  const [delayed, setDelayed] = useState(false);
  const [expanded, setExpanded] = useState(false);
  const [category, setCategory] = useState<"bowl_score" | "cfp_score" | "postseason_total">("postseason_total");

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
  const leaders = sorted.filter((row) => row[category] === best).length;
  const visible = expanded ? sorted : sorted.slice(0, 6);

  return (
    <section className="mt-4 rounded-2xl border border-border bg-card p-4" aria-labelledby="league-postseason-scores">
      <h2 id="league-postseason-scores" className="text-xl font-black">League postseason scorecard</h2>
      <p className="mt-1 text-sm text-muted">
        Running totals from final games. Combined points are for this scoreboard only, not bracket advancement.
      </p>
      <div className="my-3 flex flex-wrap gap-x-4 gap-y-2 text-sm font-bold text-primary">
        <Link href="/board">Weekly scorecards</Link>
        <Link href="/postseason">Bowl + CFP picks</Link>
      </div>
      <div className="flex flex-wrap gap-2 text-sm" aria-label="Sort scores">
        <button type="button" className="min-h-11 rounded-xl border px-3 aria-pressed:border-primary" aria-pressed={category === "postseason_total"} onClick={() => setCategory("postseason_total")}>Total</button>
        <button type="button" className="min-h-11 rounded-xl border px-3 aria-pressed:border-primary" aria-pressed={category === "cfp_score"} onClick={() => setCategory("cfp_score")}>CFP</button>
        <button type="button" className="min-h-11 rounded-xl border px-3 aria-pressed:border-primary" aria-pressed={category === "bowl_score"} onClick={() => setCategory("bowl_score")}>Bowls</button>
      </div>
      {delayed && <p className="mt-3 text-sm text-muted" role="status">{rows ? "Score updates delayed. Showing the last available totals." : "Scores are temporarily unavailable. Retrying automatically."}</p>}
      {!rows && !delayed && <p className="mt-3 text-sm text-muted" role="status">Loading league scores…</p>}
      {rows?.length === 0 && <p className="mt-3 text-sm text-muted">No league entries have posted yet.</p>}
      {sorted.length > 0 && (
        <table className="mt-3 w-full text-sm">
          <thead><tr className="text-muted"><th scope="col" className="text-left">Player</th><th scope="col" className="text-right">Bowls</th><th scope="col" className="text-right">CFP</th><th scope="col" className="text-right">Total</th></tr></thead>
          <tbody>
            {visible.map((row) => (
              <tr key={row.user_id} className="border-t border-border">
                <th scope="row" className="py-2 pr-2 text-left">
                  {names[row.user_id] || "League player"}
                  {best !== null && best > 0 && row[category] === best && <span className="ml-2 text-xs text-primary">{leaders > 1 ? "Tied lead" : "Leading"}</span>}
                </th>
                <td className="text-right tabular-nums">{row.bowl_score ?? "—"}</td>
                <td className="text-right tabular-nums">{row.cfp_score ?? "—"}</td>
                <td className="text-right font-bold tabular-nums">{row.bowl_score === null && row.cfp_score === null ? "—" : row.postseason_total}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {sorted.length > 6 && <button type="button" className="mt-1 min-h-11 text-sm font-bold text-primary" aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>{expanded ? "Show fewer" : "Show all " + sorted.length + " players"}</button>}
    </section>
  );
}
