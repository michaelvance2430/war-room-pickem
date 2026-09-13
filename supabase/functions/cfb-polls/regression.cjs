// node regression.cjs /path/to/typescript/lib/typescript.js
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.argv[2]);
const source = fs.readFileSync(__dirname + '/index.ts', 'utf8').replace(/^import .*;\n/, '');
const compiled = ts.transpileModule(source, {compilerOptions: {target: ts.ScriptTarget.ES2022}, reportDiagnostics: true});
assert.equal(compiled.diagnostics.length, 0);
const ids = Array.from({length:12}, (_,i) => String(i));
async function run({submitted = false, count = 3, past = false, action, ranked = ids, conflict = false, failure = '', member = true} = {}) {
  let handler, writes = 0;
  const ballots = Array.from({length:count}, (_,i) => ({user_id: String(i+1),ranked_team_ids:ids}));
  if (submitted) ballots.push({user_id:'caller',ranked_team_ids:ids});
  const deadline = past ? '2026-09-11T00:00:00Z' : '2099-01-01T00:00:00Z';
  const fetch = async (url, options = {}) => {
    if (failure && url.includes(failure)) return new Response('{}',{status:500});
    let value;
    if (url.includes('/auth/v1/user')) value = {id:'caller'};
    else if (url.includes('/week_cards?')) value = [{lock_time:null,card_games:[{start_time:deadline}]}];
    else if (url.includes('leagues!inner')) value = member ? [{user_id:'caller',leagues:{sport_id:'cfb'}}] : [];
    else if (url.includes('/memberships?')) value = [];
    else if (url.includes('/cfb_ap_polls')) value = [{season:2026,week:2,fetched_at:new Date().toISOString(),rankings:Array.from({length:25}, (_,i)=>({id:String(i)}))}];
    else if (url.includes('/cfb_member_ballots')) {
      if (options.method === 'POST') {
        assert.equal(url.includes('on_conflict'),false);
        assert.equal(options.headers.Prefer.includes('merge'),false);
        writes++;
        if (conflict) return new Response('{}',{status:409});
        ballots.push({user_id:'caller',ranked_team_ids:JSON.parse(options.body).ranked_team_ids});
      }
      value = url.includes('user_id=eq.caller') ? ballots.filter(b=>b.user_id==='caller') : ballots;
    } else throw Error('Unexpected fetch '+url);
    return new Response(JSON.stringify(value));
  };
  vm.runInNewContext(compiled.outputText,{Request,Response,Date,fetch,Deno:{env:{get:()=> 'test'},serve:fn=>handler=fn}});
  const response = await handler(new Request('https://example.test',{method:'POST',headers:{Authorization:'Bearer test'},body:JSON.stringify({leagueId:'test',week:2,action,rankedTeamIds:ranked})}));
  return {status:response.status,body:await response.json(),writes};
}
(async()=>{
  for (const past of [false,true]) {
    const sealed = await run({past,count:5});
    assert.equal(sealed.body.revealed,false); assert.deepEqual(sealed.body.memberResults,[]); assert.deepEqual(sealed.body.revealedBallots,[]);
    const filed = await run({past,submitted:true});
    assert.equal(filed.body.revealed,true); assert.equal(filed.body.memberResults.length,12); assert.equal(filed.body.revealedBallots.length,4);
  }
  const first = await run({count:0,action:'save'});
  assert.equal(first.body.revealed,true); assert.equal(first.body.official,false); assert.equal(first.body.memberResults[0].points,12);
  const fourth = await run({action:'save'});
  assert.equal(fourth.body.official,true); assert.equal(fourth.body.filedCount,4);
  const changed = await run({submitted:true,action:'save',ranked:[...ids].reverse()});
  assert.equal(changed.status,409); assert.equal(changed.writes,0);
  const retry = await run({submitted:true,past:true,action:'save'});
  assert.equal(retry.status,200); assert.equal(retry.writes,0);
  assert.equal((await run({action:'save',conflict:true})).status,409);
  assert.equal((await run({action:'save',past:true})).status,409);
  assert.equal((await run({action:'save',ranked:Array(12).fill('0')})).status,400);
  assert.equal((await run({failure:'cfb_member_ballots'})).status,503);
  assert.equal((await run({member:false})).status,403);
  console.log('PASS: sealed before submission (before/after kickoff), immediate unlock, first/fourth voter, final ballot, safe retry, concurrent conflict, deadline, validation, DB failure, membership');
})();
