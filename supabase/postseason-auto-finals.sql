create or replace function public.record_cfb_bowl_final(p_league_id uuid,p_season_key integer,p_game_id text,p_away_score integer,p_home_score integer)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare v_line public.cfb_bowl_lines%rowtype; v_winner text; v_margin numeric;
begin
 if auth.role() is distinct from 'service_role' and not exists(select from public.leagues where id=p_league_id and commissioner_id=(select auth.uid())) then
   raise exception 'Commissioner authority required'; end if;
 perform 1 from public.cfb_postseason_slates where league_id=p_league_id and season_key=p_season_key for update;
 select l.* into strict v_line from public.cfb_bowl_lines l join public.cfb_postseason_slates s using(league_id,season_key)
 cross join lateral jsonb_array_elements(s.bowl_games) g
 where l.league_id=p_league_id and l.season_key=p_season_key and l.game_id=p_game_id
 and (g->>'id',g->>'home',g->>'away')=(l.game_id,l.home,l.away);
 if v_line.kickoff>now() then raise exception 'Game has not started'; end if;
 v_margin := p_home_score+v_line.home_spread-p_away_score;
 v_winner := case when v_margin>0 then v_line.home when v_margin<0 then v_line.away else 'PUSH' end;
 insert into public.cfb_bowl_finals values(p_league_id,p_season_key,p_game_id,v_line.away,v_line.home,p_away_score,p_home_score,v_winner)
 on conflict do nothing;
 if not exists(select from public.cfb_bowl_finals where league_id=p_league_id and season_key=p_season_key and game_id=p_game_id
   and away_score=p_away_score and home_score=p_home_score) then raise exception 'A different final is already recorded'; end if;
 update public.cfb_postseason_results set bowl_results=bowl_results||jsonb_build_object(p_game_id,v_winner)
 where league_id=p_league_id and season_key=p_season_key;
 if not found then
   insert into public.cfb_postseason_results(league_id,season_key,bowl_results)
   values(p_league_id,p_season_key,jsonb_build_object(p_game_id,v_winner));
 end if;
 return v_winner;
end;$$;
revoke all on function public.record_cfb_bowl_final(uuid,integer,text,integer,integer) from public,anon;
grant execute on function public.record_cfb_bowl_final(uuid,integer,text,integer,integer) to authenticated;

create or replace function public.validate_and_score_cfb_postseason_results() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $function$
declare v_slate public.cfb_postseason_slates%rowtype; v_bowl_count integer; v_cfp_count integer;
  v_seeds text[]; v_raw integer;
begin
  if auth.role() is distinct from 'service_role' and not exists(select 1 from public.leagues l where l.id=new.league_id and l.commissioner_id=(select auth.uid())) then
    raise exception 'Commissioner postseason authority required';
  end if;
  select * into v_slate from public.cfb_postseason_slates where league_id=new.league_id and season_key=new.season_key;
  if not found then raise exception 'Publish the postseason slate first'; end if;
  if tg_op='UPDATE' and (exists(select 1 from jsonb_each_text(old.bowl_results) o where new.bowl_results->>o.key is distinct from o.value) or
    exists(select 1 from jsonb_each_text(old.cfp_results) o where new.cfp_results->>o.key is distinct from o.value)) then
    raise exception 'Recorded postseason winners are permanent';
  end if;
  if exists(select 1 from jsonb_each_text(new.bowl_results) r where not exists(
    select 1 from jsonb_array_elements(v_slate.bowl_games) g where g->>'id'=r.key and r.value in (g->>'away',g->>'home','PUSH')
  )) then raise exception 'Invalid bowl result'; end if;
  if new.season_key >= 2026 and not exists(select from public.leagues where id=new.league_id and mode='foundry')
    and exists(select from jsonb_each_text(new.bowl_results) r where not exists(
      select from public.cfb_bowl_finals f where f.league_id=new.league_id and f.season_key=new.season_key
      and f.game_id=r.key and f.covering_team=r.value)) then
    raise exception 'Enter the final scores to grade the frozen bowl spread'; end if;
  if exists(select 1 from jsonb_object_keys(new.cfp_results) k where k not in ('r1a','r1b','r1c','r1d','q1','q2','q3','q4','s1','s2','final')) then
    raise exception 'Invalid CFP game id';
  end if;
  select array_agg(value#>>'{}' order by ord) into v_seeds from jsonb_array_elements(v_slate.cfp_seeds) with ordinality s(value,ord);
  if new.cfp_results ? 'r1a' and new.cfp_results->>'r1a' not in (v_seeds[5],v_seeds[12]) then raise exception 'Invalid r1a winner'; end if;
  if new.cfp_results ? 'r1b' and new.cfp_results->>'r1b' not in (v_seeds[8],v_seeds[9]) then raise exception 'Invalid r1b winner'; end if;
  if new.cfp_results ? 'r1c' and new.cfp_results->>'r1c' not in (v_seeds[7],v_seeds[10]) then raise exception 'Invalid r1c winner'; end if;
  if new.cfp_results ? 'r1d' and new.cfp_results->>'r1d' not in (v_seeds[6],v_seeds[11]) then raise exception 'Invalid r1d winner'; end if;
  if new.cfp_results ? 'q1' and (not new.cfp_results ? 'r1a' or new.cfp_results->>'q1' not in (v_seeds[4],new.cfp_results->>'r1a')) then raise exception 'Invalid q1 winner'; end if;
  if new.cfp_results ? 'q2' and (not new.cfp_results ? 'r1b' or new.cfp_results->>'q2' not in (v_seeds[1],new.cfp_results->>'r1b')) then raise exception 'Invalid q2 winner'; end if;
  if new.cfp_results ? 'q3' and (not new.cfp_results ? 'r1c' or new.cfp_results->>'q3' not in (v_seeds[2],new.cfp_results->>'r1c')) then raise exception 'Invalid q3 winner'; end if;
  if new.cfp_results ? 'q4' and (not new.cfp_results ? 'r1d' or new.cfp_results->>'q4' not in (v_seeds[3],new.cfp_results->>'r1d')) then raise exception 'Invalid q4 winner'; end if;
  if new.cfp_results ? 's1' and (not (new.cfp_results ? 'q1' and new.cfp_results ? 'q2') or new.cfp_results->>'s1' not in (new.cfp_results->>'q1',new.cfp_results->>'q2')) then raise exception 'Invalid s1 winner'; end if;
  if new.cfp_results ? 's2' and (not (new.cfp_results ? 'q3' and new.cfp_results ? 'q4') or new.cfp_results->>'s2' not in (new.cfp_results->>'q3',new.cfp_results->>'q4')) then raise exception 'Invalid s2 winner'; end if;
  if new.cfp_results ? 'final' and (not (new.cfp_results ? 's1' and new.cfp_results ? 's2') or new.cfp_results->>'final' not in (new.cfp_results->>'s1',new.cfp_results->>'s2')) then raise exception 'Invalid champion'; end if;
  new.updated_at=now();
  select count(*) into v_bowl_count from jsonb_object_keys(new.bowl_results);
  select count(*) into v_cfp_count from jsonb_object_keys(new.cfp_results);
  update public.cfb_postseason_entries e set bowl_score=case when v_bowl_count=25 then
    case when e.dead_hand then case when coalesce((select sum(case when e.season_key >= 2026 then 4 else (e.bowl_allocations->>r.key)::integer end) from jsonb_each_text(new.bowl_results) r where e.bowl_picks->>r.key=r.value),0)>=60
      then round(coalesce((select sum(case when e.season_key >= 2026 then 4 else (e.bowl_allocations->>r.key)::integer end) from jsonb_each_text(new.bowl_results) r where e.bowl_picks->>r.key=r.value),0)*1.5)::integer
      else round(coalesce((select sum(case when e.season_key >= 2026 then 4 else (e.bowl_allocations->>r.key)::integer end) from jsonb_each_text(new.bowl_results) r where e.bowl_picks->>r.key=r.value),0)*0.5)::integer end
    else coalesce((select sum(case when e.season_key >= 2026 then 4 else (e.bowl_allocations->>r.key)::integer end) from jsonb_each_text(new.bowl_results) r where e.bowl_picks->>r.key=r.value),0) end else null end,
    cfp_score=case when v_cfp_count=11 then coalesce((select sum(case when r.key like 'r1%' then 1 when r.key like 'q%' then 2 when r.key like 's%' then 4 when r.key='final' then 8 else 0 end) from jsonb_each_text(new.cfp_results) r where e.cfp_picks->>r.key=r.value),0) else null end,
    updated_at=now()
  where e.league_id=new.league_id and e.season_key=new.season_key;
  return new;
end;$function$;



grant execute on function public.record_cfb_bowl_final(uuid,integer,text,integer,integer) to service_role;

create function public.record_auto_cfp_winner(p_league_id uuid,p_season_key integer,p_game_id text,p_winner text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare prior text;
begin
  perform 1 from public.cfb_postseason_slates where league_id=p_league_id and season_key=p_season_key for update;
  select cfp_results->>p_game_id into prior from public.cfb_postseason_results
    where league_id=p_league_id and season_key=p_season_key;
  if prior=p_winner then return; end if;
  if prior is not null then raise exception 'Different CFP winner already recorded'; end if;
  if found then
    update public.cfb_postseason_results set cfp_results=cfp_results||jsonb_build_object(p_game_id,p_winner)
      where league_id=p_league_id and season_key=p_season_key;
  else
    insert into public.cfb_postseason_results(league_id,season_key,cfp_results)
      values(p_league_id,p_season_key,jsonb_build_object(p_game_id,p_winner));
  end if;
end;$$;
revoke all on function public.record_auto_cfp_winner(uuid,integer,text,text) from public,anon,authenticated;
grant execute on function public.record_auto_cfp_winner(uuid,integer,text,text) to service_role;
