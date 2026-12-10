import { NextResponse } from "next/server";

export const dynamic = "force-dynamic";

export async function GET() {
  const now = new Date();
  const season = now.getUTCFullYear() - (now.getUTCMonth() < 6 ? 1 : 0);
  const url = new URL("https://site.api.espn.com/apis/site/v2/sports/football/college-football/scoreboard");
  url.search = new URLSearchParams({dates:String(season),seasontype:"3",groups:"80",limit:"200"}).toString();
  const response = await fetch(url,{next:{revalidate:300},signal:AbortSignal.timeout(10000)});
  if (!response.ok) return NextResponse.json({error:"Scoreboard unavailable"},{status:502});
  const {events} = await response.json();
  if (!Array.isArray(events)) return NextResponse.json({error:"Incomplete scoreboard"},{status:502});
  return NextResponse.json({events},{headers:{"Cache-Control":"public, s-maxage=300"}});
}
