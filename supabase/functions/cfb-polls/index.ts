import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const jsonHeaders = { "Content-Type": "application/json", "Cache-Control": "no-store" };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: jsonHeaders });
const keyFromBundle = (bundle: string, legacy: string) => {
  try {
    const value = JSON.parse(Deno.env.get(bundle) || "{}").default;
    if (value) return String(value);
  } catch { /* legacy fallback */ }
  return Deno.env.get(legacy) || "";
};

type Ranking = { id: string; name: string; market: string; rank: number; points: number; fp_votes: number };
type Ballot = { user_id: string; ranked_team_ids: string[] };
type PollMember = { user_id: string; display_name_override?: string | null; profiles?: { display_name?: string | null } | Array<{ display_name?: string | null }> | null };

// The AP poll is published weekly. Keep one shared server copy and allow at
// most one provider check per day; opening or refreshing the iOS screen never
// calls Sportradar again while this snapshot is fresh.
const AP_POLL_REFRESH_INTERVAL_MS = 24 * 60 * 60_000;

const aggregate = (ballots: Ballot[]) => {
  const points = new Map<string, number>();
  const firsts = new Map<string, number>();
  const positionVotes = new Map<string, number[]>();
  for (const ballot of ballots) {
    if (!Array.isArray(ballot.ranked_team_ids) || ballot.ranked_team_ids.length !== 12 || new Set(ballot.ranked_team_ids).size !== 12) continue;
    ballot.ranked_team_ids.forEach((id, index) => {
      points.set(id, (points.get(id) || 0) + 12 - index);
      if (index === 0) firsts.set(id, (firsts.get(id) || 0) + 1);
      const counts = positionVotes.get(id) || Array(12).fill(0);
      counts[index] += 1;
      positionVotes.set(id, counts);
    });
  }
  return [...points.keys()].sort((a, b) => {
    const primary = (points.get(b)! - points.get(a)!) || ((firsts.get(b) ?? 0) - (firsts.get(a) ?? 0));
    if (primary) return primary;
    for (let position = 1; position < 12; position += 1) {
      const positionDifference = (positionVotes.get(b)?.[position] || 0) - (positionVotes.get(a)?.[position] || 0);
      if (positionDifference) return positionDifference;
    }
    return a.localeCompare(b);
  }).slice(0, 12).map((id, index) => ({ id, rank: index + 1, points: points.get(id), firstPlaceVotes: firsts.get(id) || 0 }));
};

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return reply({ error: "POST required" }, 405);
  const authorization = request.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Authentication required" }, 401);
  const body = await request.json().catch(() => ({}));
  const leagueId = String(body.leagueId || "");
  const requestedWeek = Number(body.week);
  const season = Number(body.season || new Date().getUTCFullYear());
  if (!leagueId || !Number.isInteger(requestedWeek) || requestedWeek < 0) return reply({ error: "League and CFB week required" }, 400);

  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const publishable = keyFromBundle("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const secret = keyFromBundle("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  if (!secret) return reply({ error: "Server database secret unavailable" }, 503);
  const callerHeaders = { apikey: publishable, Authorization: authorization };
  const serviceHeaders = { apikey: secret, Authorization: `Bearer ${secret}`, "Content-Type": "application/json" };

  const [authResponse, cardResponse] = await Promise.all([
    fetch(`${supabaseUrl}/auth/v1/user`, { headers: callerHeaders }),
    fetch(`${supabaseUrl}/rest/v1/week_cards?select=lock_time,card_games(start_time)&league_id=eq.${encodeURIComponent(leagueId)}&week_number=eq.${requestedWeek}&limit=1`, { headers: serviceHeaders }),
  ]);
  if (!authResponse.ok) return reply({ error: "Could not verify league membership" }, 403);
  const user = await authResponse.json();
  if (!user?.id) return reply({ error: "Authentication required" }, 401);
  const membershipResponse = await fetch(
    `${supabaseUrl}/rest/v1/memberships?select=user_id,leagues!inner(sport_id)&league_id=eq.${encodeURIComponent(leagueId)}&user_id=eq.${encodeURIComponent(user.id)}&limit=1`,
    { headers: callerHeaders },
  );
  if (!membershipResponse.ok) return reply({ error: "Could not verify league membership" }, 403);
  const membership = (await membershipResponse.json())?.[0];
  const league = Array.isArray(membership?.leagues) ? membership.leagues[0] : membership?.leagues;
  if (!membership || league?.sport_id !== "cfb") return reply({ error: "CFB league membership required" }, 403);
  if (!cardResponse.ok) return reply({ error: "Could not load the card deadline" }, 503);
  const card = (await cardResponse.json())?.[0];
  // Match the native card: first kickoff is the deadline, with explicit lock
  // time as a fallback. Never invent a deadline relative to a page refresh.
  const kickoffs = (card?.card_games || [])
    .map((game: { start_time?: string }) => Date.parse(game.start_time || ""))
    .filter((time: number) => Number.isFinite(time));
  const revealTime = kickoffs.length > 0 ? Math.min(...kickoffs) : Date.parse(card?.lock_time || "");
  if (!Number.isFinite(revealTime)) return reply({ error: "The card schedule is not available yet" }, 409);
  const revealAt = new Date(revealTime).toISOString();

  const cacheBase = `${supabaseUrl}/rest/v1/cfb_ap_polls`;
  let cached: any = null;
  const cachedResponse = await fetch(`${cacheBase}?season=eq.${season}&order=week.desc&limit=1&select=*`, { headers: serviceHeaders });
  if (cachedResponse.ok) cached = (await cachedResponse.json())?.[0] || null;
  const fetchedAt = Date.parse(cached?.fetched_at || "");
  const stale = !cached || !Number.isFinite(fetchedAt) || Date.now() - fetchedAt >= AP_POLL_REFRESH_INTERVAL_MS;
  if (stale) {
    const providerKey = (Deno.env.get("SPORTRADAR_NCAAFB_API_KEY") || "").trim();
    if (!providerKey && !cached) return reply({ error: "Sportradar secret is not configured" }, 503);
    if (providerKey) {
      const provider = await fetch(`https://api.sportradar.com/ncaafb/trial/v7/en/polls/AP25/${season}/rankings.json`, { headers: { "x-api-key": providerKey } });
      if (provider.ok) {
        const payload = await provider.json();
        const rankings: Ranking[] = Array.isArray(payload?.rankings) ? payload.rankings : [];
        if (rankings.length === 25) {
          cached = { season, week: Number(payload?.week || requestedWeek), poll_name: payload?.poll?.name || "Associated Press Top 25", effective_at: payload?.effective_time || null, rankings, fetched_at: new Date().toISOString() };
          await fetch(`${cacheBase}?on_conflict=season,week`, { method: "POST", headers: { ...serviceHeaders, Prefer: "resolution=merge-duplicates,return=minimal" }, body: JSON.stringify(cached) });
        }
      } else if (!cached) return reply({ error: `Sportradar returned ${provider.status}` }, 502);
    }
  }
  if (!cached) return reply({ error: "AP Top 25 is not available" }, 503);

  const ballotBase = `${supabaseUrl}/rest/v1/cfb_member_ballots`;
  const selector = `league_id=eq.${encodeURIComponent(leagueId)}&season=eq.${season}&week=eq.${requestedWeek}`;
  const ownResponse = await fetch(`${ballotBase}?${selector}&user_id=eq.${encodeURIComponent(user.id)}&select=ranked_team_ids`, { headers: serviceHeaders });
  if (!ownResponse.ok) return reply({ error: "Could not load your ballot" }, 503);
  const existing = (await ownResponse.json())?.[0]?.ranked_team_ids as string[] | undefined;
  if (body.action === "save") {
    const ids = Array.isArray(body.rankedTeamIds) ? body.rankedTeamIds.map(String) : [];
    if (existing && JSON.stringify(existing) !== JSON.stringify(ids)) return reply({ error: "Your submitted ballot is final" }, 409);
    if (!existing) {
      const validIDs = new Set((cached.rankings || []).map((ranking: Ranking) => ranking.id));
      if (ids.length !== 12 || new Set(ids).size !== 12 || ids.some((id: string) => !validIDs.has(id))) return reply({ error: "Choose 12 unique AP-ranked teams" }, 400);
      if (Date.now() >= Date.parse(revealAt)) return reply({ error: "This ballot is already locked" }, 409);
      // Insert only: the primary key prevents concurrent submissions overwriting
      // the first ballot, even if both requests passed the read above.
      const saveResponse = await fetch(ballotBase, {
        method: "POST", headers: { ...serviceHeaders, Prefer: "return=minimal" },
        body: JSON.stringify({ league_id: leagueId, season, week: requestedWeek, user_id: user.id, ranked_team_ids: ids, reveal_at: revealAt, updated_at: new Date().toISOString() }),
      });
      if (saveResponse.status === 409) return reply({ error: "Your ballot has already been submitted and is final" }, 409);
      if (!saveResponse.ok) return reply({ error: "The room rejected that ballot" }, 500);
    }
  }

  const ballotsResponse = await fetch(`${ballotBase}?${selector}&select=user_id,ranked_team_ids`, { headers: serviceHeaders });
  if (!ballotsResponse.ok) return reply({ error: "Could not load the members' votes" }, 503);
  const ballots: Ballot[] = await ballotsResponse.json();
  const own = ballots.find((ballot) => ballot.user_id === user.id)?.ranked_team_ids || [];
  const revealed = own.length === 12 && new Set(own).size === 12;
  let revealedBallots: Array<{ voterId: string; voterName: string; rankedTeamIds: string[] }> = [];
  if (revealed && ballots.length > 0) {
    const voterIds = [...new Set(ballots.map((ballot) => ballot.user_id))];
    const memberSelector = voterIds.join(",");
    const membersResponse = await fetch(
      `${supabaseUrl}/rest/v1/memberships?league_id=eq.${encodeURIComponent(leagueId)}&user_id=in.(${memberSelector})&select=user_id,display_name_override,profiles(display_name)`,
      { headers: serviceHeaders },
    );
    const members: PollMember[] = membersResponse.ok ? await membersResponse.json() : [];
    const names = new Map(members.map((member) => {
      const profile = Array.isArray(member.profiles) ? member.profiles[0] : member.profiles;
      return [member.user_id, member.display_name_override || profile?.display_name || "League Member"];
    }));
    revealedBallots = ballots.map((ballot) => ({
      voterId: ballot.user_id,
      voterName: names.get(ballot.user_id) || "League Member",
      rankedTeamIds: ballot.ranked_team_ids,
    }));
  }
  return reply({
    season: cached.season, pollWeek: cached.week, roomWeek: requestedWeek, pollName: cached.poll_name,
    effectiveAt: cached.effective_at, fetchedAt: cached.fetched_at, rankings: cached.rankings,
    filedCount: new Set(ballots.map((ballot) => ballot.user_id)).size, official: new Set(ballots.map((ballot) => ballot.user_id)).size >= 4,
    revealAt, revealed, ownBallot: own, memberResults: revealed ? aggregate(ballots) : [], revealedBallots,
  });
});
