// Selection Day field. Sources: College Football Playoff's December 6 selection
// announcement and On3's confirmed 2026–27 bowl pairings, checked December 7.
// Order follows the named Marquee 15 and Sicko 10 in the iPhone app.
import type { CfbPostseasonBowlGame } from "./cfb-cloud";

const matchups = [
  ["Citrus Bowl", "Oklahoma", "Wisconsin"],
  ["Alamo Bowl", "Oregon", "Houston"],
  ["Music City Bowl", "Kentucky", "Penn State"],
  ["Gator Bowl", "Louisville", "Auburn"],
  ["Texas Bowl", "Baylor", "Missouri"],
  ["ReliaQuest Bowl", "Florida", "Nebraska"],
  ["Las Vegas Bowl", "USC", "Ole Miss"],
  ["Sun Bowl", "SMU", "UCLA"],
  ["Pop-Tarts Bowl", "Clemson", "Oklahoma State"],
  ["Holiday Bowl", "Duke", "Arizona"],
  ["Liberty Bowl", "LSU", "Iowa State"],
  ["Duke's Mayo Bowl", "North Carolina", "Illinois"],
  ["Pinstripe Bowl", "Virginia", "Northwestern"],
  ["Independence Bowl", "Arizona State", "Washington"],
  ["Armed Forces Bowl", "Air Force", "UTSA"],
  ["68 Ventures Bowl", "Central Michigan", "Marshall"],
  ["Salute to Veterans Bowl", "Tulsa", "Kennesaw State"],
  ["Cure Bowl", "Georgia Southern", "Toledo"],
  ["Myrtle Beach Bowl", "Appalachian State", "Middle Tennessee"],
  ["Frisco Bowl", "New Mexico", "Liberty"],
  ["Famous Idaho Potato Bowl", "Texas State", "Western Michigan"],
  ["New Orleans Bowl", "Jacksonville State", "Louisiana"],
  ["New Mexico Bowl", "Tulane", "Wyoming"],
  ["Birmingham Bowl", "South Carolina", "East Carolina"],
  ["First Responder Bowl", "Memphis", "Louisiana Tech"],
];

export const cfpSeeds2026 = [
  "Georgia", "Utah", "Notre Dame", "Wake Forest", "Texas", "Tennessee",
  "Miami (FL)", "BYU", "Indiana", "Texas Tech", "Iowa", "Boise State",
];

export function bowlField2026(): CfbPostseasonBowlGame[] {
  return matchups.map(([name, away, home], index) => {
    const tier = index < 15 ? "marquee" : "sicko";
    return { id: `${tier}-${index + 1}`, name, tier, away, home,
      rank: tier === "marquee" ? index + 1 : index - 14 };
  });
}
