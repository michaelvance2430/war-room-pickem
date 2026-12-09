import assert from "node:assert/strict";
import { matchBowlOdds } from "../src/lib/postseason/bowl-lines.ts";

const bowl = { id: "test", away: "Oklahoma", home: "Wisconsin" };
const event = { id: "A", awayTeam: "Wisconsin Badgers", homeTeam: "Oklahoma Sooners", spread: -3, bookmaker: "Example" };
const match = games => matchBowlOdds([bowl], games).test;
assert.equal(match([event]).homeSpread, 3);
assert.equal(match([event]).label, "Oklahoma -3 · Example");
assert.equal(match([{ ...event, spread: 0 }]).label, "Pick’em · Example");
assert.equal(match([{ ...event, homeTeam: "Oklahoma State Cowboys" }]), undefined);
assert.equal(match([event, { ...event, id: "B" }]), undefined);
assert.equal(match([]), undefined);
console.log("Bowl line matching passed");
