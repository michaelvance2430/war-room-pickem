// node regression.cjs /path/to/typescript/lib/typescript.js
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require(process.argv[2]);
const source = fs.readFileSync(__dirname + '/index.ts', 'utf8').replace(/^import .*;\n/gm, '');
const compiled = ts.transpileModule(source, {compilerOptions: {target: ts.ScriptTarget.ES2022}, reportDiagnostics: true});
assert.equal(compiled.diagnostics.length, 0);

async function run({valid = true, confirmation = true, blocked = false, storageFailure = false, authDeleteFailure = false} = {}) {
  let handler;
  const calls = [];
  const client = {
    auth: {
      getUser: async token => {
        assert.equal(token, 'existing-session');
        return {data: {user: valid ? {id: 'disposable-user'} : null}, error: valid ? null : new Error('invalid')};
      },
      signInWithPassword: () => { throw new Error('Deletion must not request a password'); },
      admin: {
        signOut: async (token, scope) => { assert.equal(token, 'existing-session'); assert.equal(scope, 'global'); calls.push('signOut'); return {error: null}; },
        deleteUser: async id => { assert.equal(id, 'disposable-user'); calls.push('deleteUser'); return {error: authDeleteFailure ? new Error('delete failed') : null}; },
      },
    },
    storage: {from: () => ({
      list: async () => ({data: [], error: storageFailure ? new Error('storage failed') : null}),
      remove: async () => ({error: null}),
    })},
    rpc: async name => {
      calls.push(name);
      if (name === 'begin_account_deletion') return {data: blocked ? {ok: false, blocked: 'commissioner', ownedRooms: 1} : {ok: true}, error: null};
      if (name === 'redact_account_data') return {data: {ok: true, stage: 'deleting_auth_user'}, error: null};
      return {data: {ok: true}, error: null};
    },
  };
  vm.runInNewContext(compiled.outputText, {
    Deno: {env: {get: () => 'test-only'}, serve: fn => handler = fn},
    createClient: () => client, Response, crypto: {randomUUID: () => 'operation'},
  });
  const response = await handler(new Request('https://example.test/delete-account', {
    method: 'POST', headers: {authorization: 'Bearer existing-session'},
    body: JSON.stringify({confirmation: confirmation ? 'BURN THE DOSSIER' : 'wrong'}),
  }));
  return {status: response.status, body: await response.json(), calls};
}

(async () => {
  const success = await run();
  assert.equal(success.status, 200);
  assert.equal(success.body.stage, 'complete');
  assert.deepEqual(success.calls, ['begin_account_deletion', 'signOut', 'redact_account_data', 'deleteUser', 'complete_account_deletion']);
  for (const input of [{valid: false}, {confirmation: false}]) {
    const result = await run(input);
    assert.ok([400, 401].includes(result.status));
    assert.deepEqual(result.calls, []);
  }
  const blocked = await run({blocked: true});
  assert.equal(blocked.status, 409);
  assert.deepEqual(blocked.calls, ['begin_account_deletion']);
  for (const input of [{storageFailure: true}, {authDeleteFailure: true}]) {
    const result = await run(input);
    assert.equal(result.status, 500);
    assert.ok(result.calls.includes('fail_account_deletion'));
    assert.ok(!result.calls.includes('complete_account_deletion'));
  }
  console.log('PASS: existing-session deletion without password, invalid session, confirmation, owner block, storage/auth failures and completion ordering');
})().catch(error => { console.error(error); process.exitCode = 1; });
