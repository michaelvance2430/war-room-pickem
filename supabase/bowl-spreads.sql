-- The first posted pregame spread is the league line. Store matchup names so an
-- unpublished edit or a replacement field cannot inherit a different game's line.
create table public.cfb_bowl_lines (
  league_id uuid not null, season_key integer not null, game_id text not null,
  away text not null, home text not null, event_id text not null, home_spread numeric not null,
  bookmaker text not null, kickoff timestamptz not null, captured_at timestamptz not null default now(),
  primary key (league_id,season_key,game_id,away,home),
  foreign key (league_id,season_key) references public.cfb_postseason_slates on delete cascade,
  check (captured_at < kickoff)
);
alter table public.cfb_bowl_lines enable row level security;
revoke all on public.cfb_bowl_lines from public,anon,authenticated;
grant select on public.cfb_bowl_lines to authenticated;
grant select,insert on public.cfb_bowl_lines to service_role;
create policy member_reads on public.cfb_bowl_lines for select to authenticated using(public.is_league_member(league_id));

create function public.cfb_bowl_line_labels(p_league_id uuid,p_season_key integer)
returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_object_agg(l.game_id,
   (case when l.home_spread=0 then 'Pick’em' else
     (case when l.home_spread<0 then l.home else l.away end)||' -'||abs(l.home_spread)::text end)
     ||' · '||l.bookmaker),'{}'::jsonb)
 from public.cfb_bowl_lines l join public.cfb_postseason_slates s using(league_id,season_key)
 cross join lateral jsonb_array_elements(s.bowl_games) g
 where l.league_id=p_league_id and l.season_key=p_season_key and
   (g->>'id',g->>'home',g->>'away')=(l.game_id,l.home,l.away);
$$;
revoke all on function public.cfb_bowl_line_labels(uuid,integer) from public,anon;
grant execute on function public.cfb_bowl_line_labels(uuid,integer) to authenticated;

create table public.cfb_bowl_line_sync (id boolean primary key check(id), last_pull timestamptz not null);
alter table public.cfb_bowl_line_sync enable row level security;
revoke all on public.cfb_bowl_line_sync from public,anon,authenticated;
grant select,insert,update on public.cfb_bowl_line_sync to service_role;
create function public.claim_bowl_line_sync() returns boolean language sql volatile security invoker set search_path='' as $$
 with claim as (insert into public.cfb_bowl_line_sync values(true,now())
 on conflict(id) do update set last_pull=now() where public.cfb_bowl_line_sync.last_pull<now()-interval '5 minutes'
 returning id) select exists(select from claim);
$$;
revoke all on function public.claim_bowl_line_sync() from public,anon,authenticated;
grant execute on function public.claim_bowl_line_sync() to service_role;

create table public.cfb_bowl_finals (
  league_id uuid not null, season_key integer not null, game_id text not null,
  away text not null, home text not null, away_score integer not null check (away_score between 0 and 999),
  home_score integer not null check(home_score between 0 and 999), covering_team text not null,
  primary key(league_id,season_key,game_id),
  foreign key(league_id,season_key,game_id,away,home)
    references public.cfb_bowl_lines(league_id,season_key,game_id,away,home) on delete cascade
);
alter table public.cfb_bowl_finals enable row level security;
revoke all on public.cfb_bowl_finals from public,anon,authenticated;
grant select on public.cfb_bowl_finals to authenticated;
create policy member_reads on public.cfb_bowl_finals for select to authenticated using(public.is_league_member(league_id));

create function public.record_cfb_bowl_final(p_league_id uuid,p_season_key integer,p_game_id text,p_away_score integer,p_home_score integer)
returns text language plpgsql security definer set search_path=public,pg_temp as $$
declare v_line public.cfb_bowl_lines%rowtype; v_winner text; v_margin numeric;
begin
 if not exists(select from public.leagues where id=p_league_id and commissioner_id=(select auth.uid())) then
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
 insert into public.cfb_postseason_results(league_id,season_key,bowl_results)
 values(p_league_id,p_season_key,jsonb_build_object(p_game_id,v_winner))
 on conflict(league_id,season_key) do update set bowl_results=cfb_postseason_results.bowl_results||excluded.bowl_results;
 return v_winner;
end;$$;
revoke all on function public.record_cfb_bowl_final(uuid,integer,text,integer,integer) from public,anon;
grant execute on function public.record_cfb_bowl_final(uuid,integer,text,integer,integer) to authenticated;

create or replace function public.validate_and_score_cfb_postseason_results() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $function$
declare v_slate public.cfb_postseason_slates%rowtype; v_bowl_count integer; v_cfp_count integer;
  v_seeds text[]; v_raw integer;
begin
  if not exists(select 1 from public.leagues l where l.id=new.league_id and l.commissioner_id=(select auth.uid())) then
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


CREATE OR REPLACE FUNCTION public.score_foundry_postseason_week(p_league_id uuid, p_season_key integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_uid uuid:=(select auth.uid()); v_league public.leagues%rowtype; v_slate public.cfb_postseason_slates%rowtype;
  v_phase text; v_bowl jsonb:='{}'::jsonb; v_cfp jsonb:='{}'::jsonb; v_add jsonb:='{}'::jsonb; v_seeds jsonb;
  v_next integer; v_dispatch_id uuid; v_entry record; v_crown record; v_shame record; v_bowl_open integer; v_bowl_rest integer; v_dead integer; v_cfp_round integer; v_delta integer; v_before integer;
begin
  select * into v_league from public.leagues where id=p_league_id for update;
  if not found or v_uid<>'09544d2b-6eca-4131-a321-c000586c9029'::uuid or v_league.mode<>'foundry' or v_league.commissioner_id<>v_uid then raise exception 'Creator Foundry only'; end if;
  if exists(select 1 from public.memberships where league_id=p_league_id and not is_bot and user_id<>v_uid) then raise exception 'Human roster detected'; end if;
  select * into v_slate from public.cfb_postseason_slates where league_id=p_league_id and season_key=p_season_key;
  if not found then raise exception 'Foundry postseason field is missing'; end if;
  v_phase:=case v_league.current_week-v_league.regular_season_weeks when 2 then 'bowl_opening' when 3 then 'bowl_finale_round1' when 4 then 'quarterfinals' when 5 then 'semifinals' when 6 then 'championship' end;
  if v_phase is null then raise exception 'No scoreable Foundry postseason week is active'; end if;
  if exists(select 1 from public.postseason_scorecards where league_id=p_league_id and season_key=p_season_key and week_number=v_league.current_week) then raise exception 'This postseason week is already certified'; end if;
  if not exists(select 1 from public.cfb_postseason_entries where league_id=p_league_id and season_key=p_season_key and case when v_phase='bowl_opening' then bowl_locked_at is not null else cfp_locked_at is not null end) then raise exception 'Lock Week before Score Week'; end if;
  select coalesce(bowl_results,'{}'::jsonb),coalesce(cfp_results,'{}'::jsonb) into v_bowl,v_cfp from public.cfb_postseason_results where league_id=p_league_id and season_key=p_season_key;
  v_bowl:=coalesce(v_bowl,'{}'::jsonb); v_cfp:=coalesce(v_cfp,'{}'::jsonb);
  if v_phase like 'bowl_%' then
    select coalesce(jsonb_object_agg(game->>'id',case when ord%2=0 then game->>'away' else game->>'home' end),'{}'::jsonb) into v_add from jsonb_array_elements(v_slate.bowl_games) with ordinality g(game,ord) where (v_phase='bowl_opening' and ord<=15) or (v_phase='bowl_finale_round1' and ord>15);
    v_bowl:=v_add||v_bowl;
  end if;
  v_seeds:=v_slate.cfp_seeds;
  if v_phase='bowl_finale_round1' then v_add:=jsonb_build_object('r1a',v_seeds->>4,'r1b',v_seeds->>7,'r1c',v_seeds->>6,'r1d',v_seeds->>5); v_cfp:=v_add||v_cfp;
  elsif v_phase='quarterfinals' then v_add:=jsonb_build_object('q1',v_seeds->>3,'q2',v_seeds->>0,'q3',v_seeds->>1,'q4',v_seeds->>2); v_cfp:=v_add||v_cfp;
  elsif v_phase='semifinals' then v_add:=jsonb_build_object('s1',v_seeds->>3,'s2',v_seeds->>1); v_cfp:=v_add||v_cfp;
  elsif v_phase='championship' then v_add:=jsonb_build_object('final',v_seeds->>3); v_cfp:=v_add||v_cfp; end if;
  insert into public.cfb_postseason_results(league_id,season_key,bowl_results,cfp_results) values(p_league_id,p_season_key,v_bowl,v_cfp)
  on conflict(league_id,season_key) do update set bowl_results=excluded.bowl_results,cfp_results=excluded.cfp_results,updated_at=now();

  for v_entry in select e.*,m.total_points from public.cfb_postseason_entries e join public.memberships m on m.league_id=e.league_id and m.user_id=e.user_id where e.league_id=p_league_id and e.season_key=p_season_key loop
    select coalesce(sum(case when v_entry.season_key >= 2026 then 4 else (v_entry.bowl_allocations->>r.key)::integer end),0) into v_bowl_open from jsonb_each_text(v_bowl) r join lateral (select ord from jsonb_array_elements(v_slate.bowl_games) with ordinality g(game,ord) where game->>'id'=r.key) x on true where x.ord<=15 and v_entry.bowl_picks->>r.key=r.value;
    select coalesce(sum(case when v_entry.season_key >= 2026 then 4 else (v_entry.bowl_allocations->>r.key)::integer end),0) into v_bowl_rest from jsonb_each_text(v_bowl) r join lateral (select ord from jsonb_array_elements(v_slate.bowl_games) with ordinality g(game,ord) where game->>'id'=r.key) x on true where x.ord>15 and v_entry.bowl_picks->>r.key=r.value;
    v_dead:=case when v_entry.dead_hand and (select count(*) from jsonb_object_keys(v_bowl))=25 then
      (case when v_bowl_open+v_bowl_rest>=60 then round((v_bowl_open+v_bowl_rest)*1.5)::integer else round((v_bowl_open+v_bowl_rest)*0.5)::integer end)-v_bowl_open-v_bowl_rest else 0 end;
    v_cfp_round:=coalesce((select sum(case when r.key like 'r1%' then 1 when r.key like 'q%' then 2 when r.key like 's%' then 4 when r.key='final' then 8 else 0 end) from jsonb_each_text(v_add) r where v_entry.cfp_picks->>r.key=r.value),0);
    v_delta:=case v_phase when 'bowl_opening' then v_bowl_open when 'bowl_finale_round1' then v_bowl_rest+v_dead+v_cfp_round else v_cfp_round end;
    v_before:=v_entry.total_points;
    insert into public.postseason_scorecards(league_id,user_id,season_key,week_number,phase,components,weekly_total,season_total_before,season_total_after)
    values(p_league_id,v_entry.user_id,p_season_key,v_league.current_week,v_phase,
      case v_phase
        when 'bowl_opening' then jsonb_build_array(jsonb_build_object('label','Opening 15 bowl picks','points',v_bowl_open))
        when 'bowl_finale_round1' then jsonb_build_array(jsonb_build_object('label','Final 10 bowl picks','points',v_bowl_rest),jsonb_build_object('label',case when v_entry.dead_hand then 'Dead Hand adjustment' else 'Dead Hand not armed' end,'points',v_dead),jsonb_build_object('label','CFP Round 1 bracket','points',v_cfp_round))
        when 'quarterfinals' then jsonb_build_array(jsonb_build_object('label','CFP quarterfinal bracket','points',v_cfp_round))
        when 'semifinals' then jsonb_build_array(jsonb_build_object('label','CFP semifinal bracket','points',v_cfp_round))
        else jsonb_build_array(jsonb_build_object('label','National Championship bracket','points',v_cfp_round)) end,
      v_delta,v_before,v_before+v_delta);
    update public.memberships set total_points=total_points+v_delta,weekly_points=coalesce(weekly_points,array[]::integer[]) || array_fill(0,array[greatest(0,v_league.current_week-coalesce(array_length(weekly_points,1),0))]) || array[v_delta],weeks_played=weeks_played+1,best_week=greatest(coalesce(best_week,v_delta),v_delta),worst_week=least(coalesce(worst_week,v_delta),v_delta) where league_id=p_league_id and user_id=v_entry.user_id;
  end loop;
  with ranked_before as (select user_id,row_number() over(order by season_total_before desc,user_id)::integer r from public.postseason_scorecards where league_id=p_league_id and season_key=p_season_key and week_number=v_league.current_week)
  update public.postseason_scorecards s set rank_before=r.r from ranked_before r where s.league_id=p_league_id and s.season_key=p_season_key and s.week_number=v_league.current_week and s.user_id=r.user_id;
  with ranked as (select user_id,row_number() over(order by total_points desc,coalesce(display_name_override,''),user_id)::integer r from public.memberships where league_id=p_league_id)
  update public.postseason_scorecards s set rank_after=r.r from ranked r where s.league_id=p_league_id and s.season_key=p_season_key and s.week_number=v_league.current_week and s.user_id=r.user_id;
  select coalesce(p.display_name,'Foundry Bot') name,s.weekly_total points into v_crown from public.postseason_scorecards s left join public.profiles p on p.id=s.user_id where s.league_id=p_league_id and s.season_key=p_season_key and s.week_number=v_league.current_week order by s.weekly_total desc,coalesce(p.display_name,'Foundry Bot'),s.user_id limit 1;
  select coalesce(p.display_name,'Foundry Bot') name,s.weekly_total points into v_shame from public.postseason_scorecards s left join public.profiles p on p.id=s.user_id where s.league_id=p_league_id and s.season_key=p_season_key and s.week_number=v_league.current_week order by s.weekly_total asc,coalesce(p.display_name,'Foundry Bot'),s.user_id limit 1;

  insert into public.gazette_editions(league_id,week_number,week_label,volume_label,payload) values(p_league_id,v_league.current_week,
    case v_phase when 'bowl_opening' then 'Bowl Week' when 'bowl_finale_round1' then 'Bowls + CFP Round 1' when 'quarterfinals' then 'CFP Quarterfinals' when 'semifinals' then 'CFP Semifinals' else 'National Championship' end,
    'Postseason Special',jsonb_build_object('weekIndex',v_league.current_week,'weekLabel',upper(replace(v_phase,'_',' ')),'volumeLabel','Postseason Special','sportId','cfb','masthead','THE WAR ROOM DISPATCH','tagline','THE PHASE CHANGED. THE PAPER GOT LOUDER.','coverageLine',upper(replace(v_phase,'_',' ')),'stampLine',case when v_phase='championship' then 'A CHAMPION HAS BEEN CROWNED' else 'SURVIVE AND ADVANCE' end,
      'crown',jsonb_build_object('headline',v_crown.name||' OWNS THIS ROUND','names',jsonb_build_array(v_crown.name),'pts',v_crown.points,'deck',v_crown.points||' certified points. The postseason has a new loudest person.'),
      'shame',jsonb_build_object('headline',v_shame.name||' REPORTS TO THE SHAME DESK','names',jsonb_build_array(v_shame.name),'pts',v_shame.points,'deck',v_shame.points||' points. The bracket has requested privacy.'),
      'rivalryWatch',jsonb_build_object('headline',v_crown.name||' PUTS '||v_shame.name||' ON NOTICE','names',jsonb_build_array(v_crown.name,v_shame.name),'deck','The margin for error is gone. The screenshots remain.'),
      'pullQuote',jsonb_build_object('text','Every postseason point now comes with a receipt. The excuses do not.','by','THE POSTSEASON DESK'),'sideStories',jsonb_build_array(jsonb_build_object('kicker','SCORECARD','headline','EVERY POINT CERTIFIED','body','Bowl allocations, Dead Hand, and bracket points were audited before the room advanced.')),
      'classifieds',jsonb_build_array('WANTED: a bracket without emotional damage.','FOR SALE: postseason guarantees, all expired.','LOST: perspective. Last seen before kickoff.')))
  on conflict(league_id,week_number) do update set week_label=excluded.week_label,volume_label=excluded.volume_label,payload=excluded.payload,created_at=now() returning id into v_dispatch_id;
  v_next:=v_league.current_week+1; update public.leagues set current_week=v_next where id=p_league_id;
  insert into public.foundry_season_lifecycle(league_id,stage,week_number,updated_at)
  values(p_league_id,case when v_phase='championship' then 'season_complete' else v_phase end,v_league.current_week,now())
  on conflict(league_id) do update set stage=excluded.stage,week_number=excluded.week_number,updated_at=now();
  return jsonb_build_object('ok',true,'week',v_league.current_week,'phase',v_phase,'nextWeek',v_next,'scoredCards',(select count(*) from public.postseason_scorecards where league_id=p_league_id and season_key=p_season_key and week_number=v_league.current_week),'dispatchId',v_dispatch_id);
end;$function$;

