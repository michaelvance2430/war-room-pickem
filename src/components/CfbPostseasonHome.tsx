"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { getSession } from "@/lib/league";
import { createClient } from "@/lib/supabase/client";
import { cfpMatchups, loadCfpKickoffs, loadCfbPostseasonResults, CFB_CFP_GAME_ORDER, loadCfbPostseasonSlate, loadMyCfbPostseasonEntry } from "@/lib/postseason/cfb-cloud";
import { postseasonStatus } from "@/lib/postseason/cfb-home-status";

type Status = ReturnType<typeof postseasonStatus>;

export default function CfbPostseasonHome({ isCommish }: { isCommish: boolean }) {
  const [status, setStatus] = useState<Status | null>(null);
  const [message, setMessage] = useState("Checking saved picks…");
  useEffect(() => {
    let active = true;
    let revision = 0;
    async function refresh() {
      if (document.hidden) return;
      const request = ++revision;
      const session = getSession();
      try {
        if (!session?.leagueId || !session.playerId) throw new Error();
        const [slate, entry, results] = await Promise.all([
          loadCfbPostseasonSlate(), loadMyCfbPostseasonEntry(), loadCfbPostseasonResults(),
        ]);
        if (!active || request !== revision) return;
        if (!slate || slate.bowlGames.length !== 25) {
          setStatus(null);
          setMessage("Waiting for the postseason field");
          return;
        }
        const cfpTimes = await loadCfpKickoffs(slate.seasonKey);
        const matchups = cfpMatchups(slate.cfpSeeds, { ...entry?.cfpPicks, ...results.cfpResults });
        const times: Record<string,string> = {};
        const initial = postseasonStatus(slate.bowlGames, entry, CFB_CFP_GAME_ORDER, times, Date.now());
        if (initial.pending) {
          const { data, error } = await createClient().from("cfb_bowl_lines")
            .select("game_id,away,home,kickoff").eq("league_id", slate.leagueId).eq("season_key", slate.seasonKey);
          if (error) throw error;
          for (const row of data ?? []) {
            if (slate.bowlGames.some(g => g.id === row.game_id && g.home === row.home && g.away === row.away))
              times[row.game_id] = row.kickoff;
          }
        }
        if (!active || request !== revision) return;
        if (getSession()?.playerId !== session.playerId || getSession()?.leagueId !== slate.leagueId) throw new Error();
        setStatus(postseasonStatus(slate.bowlGames, entry, CFB_CFP_GAME_ORDER, times, Date.now(), cfpTimes, results.cfpResults, matchups));
      } catch {
        if (active && request === revision) {
          setStatus(null);
          setMessage("Couldn’t verify picks. Retrying automatically.");
        }
      }
    }
    void refresh();
    const timer = window.setInterval(refresh, 60000);
    window.addEventListener("focus", refresh);
    window.addEventListener("pageshow", refresh);
    document.addEventListener("visibilitychange", refresh);
    return () => {
      active = false;
      clearInterval(timer);
      window.removeEventListener("focus", refresh);
      window.removeEventListener("pageshow", refresh);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, []);

  const tone = status?.done ? "locked" : status?.action ? "open" : "waiting";
  return (
    <section className="cfb-week-hero mb-5 sm:mb-8">
      <div data-week-state={tone} className={`home-week-hero-card rounded-2xl border-2 p-5 sm:p-6 ${
        tone === "locked" ? "home-week-state-locked" : tone === "open" ? "home-week-state-open" : "home-week-state-waiting"
      }`}>
        <p className="mb-2 text-xs font-bold uppercase tracking-widest text-white/75">CFB · Postseason</p>
        <div role="status">
          <h2 className={`text-2xl font-black ${status?.done ? "text-green-300" : "text-white"}`}>
            {status ? status.done ? "✓ You’re all set" : status.action || "Waiting for kickoff times" : message}
          </h2>
          {status && <>
            <p className="mt-2 font-bold text-white">{status.saved}/25 bowl picks saved{status.missed ? ` · ${status.missed} missed` : ""} · {status.cfpSaved}/11 CFP picks saved{status.cfpMissed ? ` · ${status.cfpMissed} missed` : ""}</p>
            <p className="mt-1 text-sm text-white/75">{status.done && "No action needed. "}Each pick locks at its own kickoff. Spreads stay fixed. Games score automatically after finals.</p>
          </>}
        </div>
        <div className="mt-4 flex flex-wrap items-center gap-4">
          <Link href="/postseason" className={`rounded-xl px-4 py-3 font-bold text-black ${status?.done ? "bg-green-400" : "bg-white"}`}>{status?.done ? "Review picks" : "Open postseason picks"}</Link>
          {isCommish && <Link href="/postseason-ops" className="text-sm text-white/80 underline">Manage postseason field</Link>}
        </div>
      </div>
    </section>
  );
}
