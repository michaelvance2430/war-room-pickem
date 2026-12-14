import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import {createRequire} from 'node:module';
const require=createRequire(import.meta.url);
const ts=require(process.argv[2]);
const source=readFileSync(new URL('../supabase/functions/delete-account/index.ts',import.meta.url),'utf8').replace(/^import .*;\n/gm,'');
const code=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.None}}).outputText;
async function run({authorization=true,confirmation='BURN THE DOSSIER',failure=false}={}) {
 let handler;const calls=[];
 const client={auth:{getUser:async()=>({data:{user:{id:'user'}},error:null}),admin:{signOut:async()=>{calls.push('signout');return {error:null}},deleteUser:async()=>{calls.push('deleteAuth');return {error:null}}}},storage:{from:()=>({list:async()=>({data:[],error:null}),remove:async()=>({error:null})})},rpc:async(name,args)=>{calls.push([name,args.p_operation_id]);if(name==='begin_account_deletion')return{data:{ok:true,operationId:'resumed-operation'},error:null};if(name==='redact_account_data')return{data:{ok:!failure,stage:failure?'failed':'deleting_auth_user'},error:null};return{data:{ok:true},error:null}}};
 vm.runInNewContext(code,{Deno:{env:{get:()=> 'configured'},serve:fn=>handler=fn},createClient:()=>client,crypto:globalThis.crypto,Response,Error});
 const response=await handler(new Request('https://test.invalid',{method:'POST',headers:authorization?{authorization:'Bearer test'}:{},body:JSON.stringify({confirmation})}));
 return{status:response.status,body:await response.json(),calls};
}
const success=await run();assert.equal(success.status,200);assert.equal(success.body.stage,'complete');assert.equal(success.body.operationId,'resumed-operation');
for(const call of success.calls.filter(Array.isArray).filter(x=>x[0]!=='begin_account_deletion'))assert.equal(call[1],'resumed-operation');
assert.equal((await run({authorization:false})).status,401);
assert.equal((await run({confirmation:'wrong'})).status,400);
const failed=await run({failure:true});assert.equal(failed.status,500);assert.ok(!failed.calls.includes('deleteAuth'));assert.ok(failed.calls.some(c=>c[0]==='fail_account_deletion'));
console.log('PASS delete-account handler: auth, explicit confirmation, complete response, resumed operation ID, redaction failure blocks Auth deletion.');
