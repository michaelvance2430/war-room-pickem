import { createClient } from "npm:@supabase/supabase-js@2";
import { cfpMatchups, CFB_CFP_GAME_ORDER } from "../_shared/cfp-bracket.ts";
import { findFinal, type FeedEvent } from "./matching.ts";

type Bowl = { id:string; away:string; home:string };
Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response(null,{status:405});
  let stage = "load slates";
  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const now = new Date();
    const season = now.getUTCFullYear() - (now.getUTCMonth() < 6 ? 1 : 0);
    const {data:slates,error} = await db.from("cfb_postseason_slates")
      .select("league_id,bowl_games,cfp_seeds,leagues!inner(mode)").eq("season_key",season).eq("leagues.mode","production");
    if (error) throw error;
    if (!slates.length) return Response.json({recorded:0});
    const url = "https://www.war-room-picks.com/api/postseason/scoreboard";
    stage = "fetch scoreboard";
    const response = await fetch(url,{signal:AbortSignal.timeout(12000)});
    if (!response.ok) throw new Error("Scoreboard HTTP " + response.status);
    const {events} = await response.json() as {events:FeedEvent[]};
    if (!Array.isArray(events)) throw new Error("Missing scoreboard events");
    stage = "load lines and results";
    const [lines,results] = await Promise.all([
      db.from("cfb_bowl_lines").select("league_id,game_id,home,away,kickoff").eq("season_key",season),
      db.from("cfb_postseason_results").select("league_id,bowl_results,cfp_results").eq("season_key",season),
    ]);
    if (lines.error || results.error) throw lines.error || results.error;
    stage = "record finals";
    let recorded = 0;
    const failures: string[] = [];
    for (const slate of slates) {
      const prior = results.data.find(row => row.league_id === slate.league_id);
      const base = {p_league_id:slate.league_id,p_season_key:season};
      for (const bowl of slate.bowl_games as Bowl[]) {
        if (prior?.bowl_results?.[bowl.id]) continue;
        const line = lines.data.find(row => row.league_id === slate.league_id && row.game_id === bowl.id &&
          row.away === bowl.away && row.home === bowl.home);
        if (!line || Date.parse(line.kickoff) > now.getTime()) continue;
        const final = findFinal(events,season,bowl.away,bowl.home,line);
        if (!final) continue;
        const {error} = await db.rpc("record_cfb_bowl_final",{...base,p_game_id:bowl.id,p_away_score:final.first,p_home_score:final.second});
        if (error) failures.push(bowl.id + ": " + error.message); else recorded++;
      }
      const winners = {...prior?.cfp_results};
      for (const id of CFB_CFP_GAME_ORDER) {
        if (winners[id]) continue;
        const [a,b] = cfpMatchups(slate.cfp_seeds,winners)[id];
        const round = id.startsWith("r1") ? "first round" : id.startsWith("q") ? "quarterfinal" :
          id.startsWith("s") ? "semifinal" : "national championship";
        const final = findFinal(events,season,a,b,{round});
        if (!final) continue;
        const {error} = await db.rpc("record_auto_cfp_winner",{...base,p_game_id:id,p_winner:final.winner});
        if (error) failures.push(id + ": " + error.message);
        else { winners[id] = final.winner; recorded++; }
      }
    }
    if (failures.length) throw new Error(failures.join(", "));
    return Response.json({season,leagues:slates.length,events:events.length,recorded});
  } catch (error) {
    console.error(error);
    const reason = error instanceof Error ? error.message : (error as {code?:string})?.code;
    return Response.json({error:"Postseason sync failed",stage,reason},{status:502});
  }
});
