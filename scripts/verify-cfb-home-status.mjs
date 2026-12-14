import assert from "node:assert/strict";
import { postseasonStatus } from "../src/lib/postseason/cfb-home-status.ts";
const games = Array.from({length:25},(_,i)=>({id:String(i),home:"A",away:"B"}));
const ids = Array.from({length:11},(_,i)=>String(i));
const entry = {bowlPicks:Object.fromEntries(games.map(g=>[g.id,"A"])), bowlLockedAt:"saved",
  cfpPicks:Object.fromEntries(ids.map(id=>[id,"X"])), cfpLockedAt:"locked"};
const check = (e, times = {}) => postseasonStatus(games,e,ids,times,Date.parse("2026-12-14T12:00Z"));
assert.equal(check(entry).done,true);
assert.equal(check({...entry,cfpLockedAt:null}).done,false);
assert.equal(check({...entry,bowlLockedAt:null}).done,false);
assert.equal(check(null).done,false);
const partial={...entry,bowlPicks:{...entry.bowlPicks,0:"Wrong team"}};
assert.equal(check(partial).done,false);
assert.equal(check(partial,{0:"2026-12-15T12:00Z"}).action,"Pick 1 more bowl game");
assert.equal(check(partial,{0:"2026-12-13T12:00Z"}).missed,1);
assert.equal(check(partial,{0:"2026-12-13T12:00Z"}).done,true);
console.log("CFB home status passed");

const late = {...entry,cfpPicks:{...entry.cfpPicks}};
delete late.cfpPicks[0];
assert.equal(check(late).done,false);
assert.equal(postseasonStatus(games,late,ids,{},Date.now(),{0:"2020-01-01"}).done,true);
assert.equal(postseasonStatus(games,entry,ids,{},Date.now(),{}, {}, {1:["Y","Z"]}).done,false);
