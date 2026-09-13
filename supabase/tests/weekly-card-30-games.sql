-- Run with psql against the test database. Every mutation is rolled back.
BEGIN;
\ir ../weekly-card-30-games-RELEASE.sql

DO $test$
declare
 league_id uuid; n integer; games jsonb; result jsonb; card_id uuid; saved_pick_id uuid; best uuid; payload jsonb;
begin
 perform set_config('request.jwt.claim.sub','09544d2b-6eca-4131-a321-c000586c9029',true);
 foreach league_id in array ARRAY['f0000000-0000-4000-8000-000000000001'::uuid,'f0000000-0000-4000-8000-000000000002'::uuid,'9f204b69-7a39-49cd-a9de-ecebac0d0c6f'::uuid] loop
 foreach n in array ARRAY[5,10,21,30,31] loop
 begin
 select jsonb_agg(jsonb_build_object('sort_order',i,'away_team','Test Away '||i,'home_team','Test Home '||i,'spread',3.5,'favorite','home','start_time',(now()+interval '2 days')::text,'bookmaker','Foundry rollback test')) into games from generate_series(0,n-1)i;
 if n=31 or (n=5 and league_id='9f204b69-7a39-49cd-a9de-ecebac0d0c6f'::uuid) then
 begin
 perform public.publish_week_card_atomic(league_id,90,games,'Test slate prop','Yes','No',3);
 raise sqlstate 'ZX002' using message='Invalid count was accepted';
 exception when raise_exception then
 if SQLERRM not like 'Select between % and 30 games' then raise; end if;
 end;
 raise sqlstate 'ZX001' using message='Rejected invalid count';
 end if;
 result:=public.publish_week_card_atomic(league_id,90,games,'Test slate prop','Yes','No',3);
 card_id:=(result->>'week_card_id')::uuid;
 select jsonb_agg(jsonb_build_object('game_id',id,'side','home','confidence',sort_order+1)) into payload from public.card_games where week_card_id=card_id;
 select id into best from public.card_games where week_card_id=card_id order by sort_order limit 1;
 begin
 perform public.save_week_picks_atomic(league_id,90,jsonb_set(payload,'{0,confidence}','2'),best,'Yes',false);
 raise sqlstate 'ZX002' using message='Duplicate confidence accepted';
 exception when raise_exception then
 if SQLERRM <> 'Use each confidence exactly once' then raise; end if;
 end;
 result:=public.save_week_picks_atomic(league_id,90,payload,best,'Yes',false);
 saved_pick_id:=(result->>'pick_id')::uuid;
 if (select count(*) from public.pick_games pg where pg.pick_id=saved_pick_id) <> n then raise exception 'Wrong saved count'; end if;
 if (select max(confidence) from public.pick_games pg where pg.pick_id=saved_pick_id) <> n then raise exception 'Missing highest confidence'; end if;
 raise sqlstate 'ZX001' using message='Test success rollback';
 exception when sqlstate 'ZX001' then null;
 end;
 end loop;
 end loop;
end $test$;
rollback;
