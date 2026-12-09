import { createClient } from "npm:@supabase/supabase-js@2";
import { matchBowlOdds } from "../../../src/lib/postseason/bowl-lines.ts";
import type { Game, OddsApiGame } from "../../../src/lib/types.ts";

Deno.serve(async () => {
  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: claimed, error: claimError } = await db.rpc("claim_bowl_line_sync");
    if (claimError) throw claimError;
    if (!claimed) return Response.json({ status: "cached" });
    const now = new Date();
    const month = now.getUTCMonth();
    if (month < 10 && month !== 0) return Response.json({ status: "offseason" });
    const year = now.getUTCFullYear() - (month === 0 ? 1 : 0);
    const { data: slates, error } = await db.from("cfb_postseason_slates")
      .select("league_id,season_key,bowl_games").eq("season_key", year);
    if (error) throw error;
    const { data: saved, error: readError } = await db.from("cfb_bowl_lines")
      .select("league_id,game_id,away,home").eq("season_key", year);
    if (readError) throw readError;
    const key = (league: string, id: string, away: string, home: string) => JSON.stringify([league,id,away,home]);
    const known = new Set(saved.map(row => key(row.league_id,row.game_id,row.away,row.home)));
    type Bowl = { id:string; away:string; home:string };
    const pending = slates.map(slate => ({ ...slate, games: (slate.bowl_games as Bowl[])
      .filter(b => !known.has(key(slate.league_id,b.id,b.away,b.home))) })).filter(s => s.games.length);
    if (!pending.length) return Response.json({ status: "complete" });
    const url = new URL("https://api.the-odds-api.com/v4/sports/americanfootball_ncaaf/odds");
    url.search = new URLSearchParams({ apiKey: Deno.env.get("ODDS_API_KEY")!, regions: "us", markets: "spreads" }).toString();
    const response = await fetch(url);
    if (!response.ok) throw new Error("Odds provider returned " + response.status);
    const events: OddsApiGame[] = await response.json();
    const games: Game[] = [];
    for (const event of events) {
      if (!(Date.parse(event.commence_time) > Date.now())) continue;
      for (const book of event.bookmakers) {
        const outcomes = book.markets.find(market => market.key === "spreads")?.outcomes || [];
        const home = outcomes.find(outcome => outcome.name === event.home_team)?.point;
        const away = outcomes.find(outcome => outcome.name === event.away_team)?.point;
        const spread = Number.isFinite(home) ? home : Number.isFinite(away) ? -away! : undefined;
        if (spread === undefined) continue;
        games.push({ id:event.id, homeTeam:event.home_team, awayTeam:event.away_team, spread,
          bookmaker:book.title, favorite:spread < 0 ? "home" : "away", startTime:event.commence_time,
          commenceTime:event.commence_time });
        break;
      }
    }
    let matched = 0;
    for (const slate of pending) {
      const odds = matchBowlOdds(slate.games, games);
      const rows = slate.games.filter(b => odds[b.id]).map(b => ({
        league_id: slate.league_id, season_key: year, game_id:b.id, home:b.home, away:b.away,
        event_id:odds[b.id].event.id, home_spread:odds[b.id].homeSpread,
        kickoff:odds[b.id].event.commenceTime, bookmaker:odds[b.id].event.bookmaker,
      }));
      if (!rows.length) continue;
      const { error } = await db.from("cfb_bowl_lines").upsert(rows, {
        onConflict:"league_id,season_key,game_id,away,home", ignoreDuplicates:true,
      });
      if (error) throw error;
      matched += rows.length;
    }
    return Response.json({ matched, providerEvents: events.length });
  } catch (cause) {
    console.error(cause instanceof Error ? cause.message : "Bowl line sync failed");
    return Response.json({ error:"Bowl line sync failed" },{status:502});
  }
});
