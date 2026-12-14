// Run with an absolute path to @electric-sql/pglite as argv[2]. Uses only an
// in-memory database; never creates messages in a real league.
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
const { PGlite } = await import(process.argv[2]);
const db = new PGlite();
await db.exec(`create table public.locker_messages (
  id uuid primary key, league_id uuid not null, user_id uuid not null,
  body text not null check (char_length(body) between 1 and 280));`);
await db.exec(readFileSync(new URL('../native-ios/Database/locker-room-replies-photos-RELEASE.sql', import.meta.url), 'utf8'));
const league = '10000000-0000-0000-0000-000000000001';
const other = '10000000-0000-0000-0000-000000000002';
const user = '20000000-0000-0000-0000-000000000001';
const parent = '30000000-0000-0000-0000-000000000001';
const reply = '30000000-0000-0000-0000-000000000002';
const image = `${league}/${user}/40000000-0000-0000-0000-000000000001.jpg`;
async function insert(id, room, replyTo = null, path = null, body = 'A clean caption') {
  return db.query('insert into locker_messages(id,league_id,user_id,body,reply_to_id,image_path) values ($1,$2,$3,$4,$5,$6)', [id,room,user,body,replyTo,path]);
}
await insert(parent, league);
await insert(reply, league, parent, image);
await assert.rejects(insert('30000000-0000-0000-0000-000000000003',other,parent), /locker_reply_same_league/);
await assert.rejects(insert('30000000-0000-0000-0000-000000000004',league,reply,image.replace(league,other)), /locker_photo_owned_path/);
await assert.rejects(insert('30000000-0000-0000-0000-000000000004',league,null,image.replace(user,other)), /locker_photo_owned_path/);
await assert.rejects(insert('30000000-0000-0000-0000-000000000004',league,null,'https://example.com/image.jpg'), /locker_photo_owned_path/);
await assert.rejects(insert('30000000-0000-0000-0000-000000000004',league,'30000000-0000-0000-0000-000000000004'), /locker_reply_not_self/);
await assert.rejects(insert('30000000-0000-0000-0000-000000000004',league,null,null,'x'.repeat(281)), /check/);
await db.query('delete from locker_messages where id=$1',[parent]);
const saved = (await db.query('select * from locker_messages where id=$1',[reply])).rows[0];
assert.equal(saved.reply_to_id, null);
assert.equal(saved.image_path,image);
assert.equal(saved.body,'A clean caption');
await db.close();
console.log('PASS: text compatibility, photo reply, cross-league/author/URL/self rejection, text limit, parent deletion preserves reply.');
