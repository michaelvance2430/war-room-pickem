-- The existing locked_at fields record submission. The server enforces each deadline.
create table public.cfb_playoff_schedule (
  season_key integer not null, game_id text not null, event_id text not null,
  kickoff timestamptz not null, primary key(season_key,game_id), unique(season_key,event_id)
);
alter table public.cfb_playoff_schedule enable row level security;
revoke all on public.cfb_playoff_schedule from public,anon,authenticated;
grant select on public.cfb_playoff_schedule to authenticated;
create policy "Read CFP schedule" on public.cfb_playoff_schedule for select to authenticated using(true);
insert into public.cfb_playoff_schedule values
(2026,'r1b','401874295','2026-12-19T01:00Z'),
(2026,'r1d','401874296','2026-12-19T17:00Z'),
(2026,'r1a','401874297','2026-12-19T20:30Z'),
(2026,'r1c','401874298','2026-12-20T00:30Z'),
(2026,'q3','401874299','2026-12-31T00:30Z'),
(2026,'q4','401874320','2027-01-01T17:00Z'),
(2026,'q2','401874342','2027-01-01T21:00Z'),
(2026,'q1','401874321','2027-01-02T01:00Z'),
(2026,'s1','401874300','2027-01-15T00:30Z'),
(2026,'s2','401874301','2027-01-16T00:30Z'),
(2026,'final','401874322','2027-01-26T00:30Z');

create function public.keep_bowl_spread() returns trigger language plpgsql set search_path='' as $$
begin
  if old.home_spread is not null and old.season_key>=2026 and
     (old.league_id,old.season_key,old.game_id,old.away,old.home) =
     (new.league_id,new.season_key,new.game_id,new.away,new.home) then
    new.home_spread:=old.home_spread;
    new.bookmaker:=old.bookmaker;
    new.captured_at:=old.captured_at;
  end if;
  return new;
end;$$;
create trigger keep_bowl_spread before update on public.cfb_bowl_lines
for each row execute function public.keep_bowl_spread();

CREATE OR REPLACE FUNCTION public.check_bowl_kickoffs()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare previous jsonb := '{}'; changed record;
begin
  if new.season_key < 2026 then return null; end if;
  if tg_op='UPDATE' then previous := old.bowl_picks; end if;
  if previous = new.bowl_picks then return null; end if;
  for changed in
    select k, g.game, line.kickoff from jsonb_object_keys(previous || new.bowl_picks) k
    left join public.cfb_postseason_slates s on s.league_id=new.league_id and s.season_key=new.season_key
    left join lateral jsonb_array_elements(s.bowl_games) g(game) on g.game->>'id'=k
    left join public.cfb_bowl_lines line on (line.league_id,line.season_key,line.game_id,line.away,line.home)
      =(s.league_id,s.season_key,k,g.game->>'away',g.game->>'home')
    where previous->k is distinct from new.bowl_picks->k
  loop
    if changed.kickoff is null then raise exception 'Kickoff unavailable for %', changed.k; end if;
    if changed.kickoff <= clock_timestamp() then raise exception 'this game is locked due to kickoff'; end if;
    if new.bowl_picks ? changed.k and coalesce(new.bowl_picks->>changed.k,'') not in
      (changed.game->>'away',changed.game->>'home') then raise exception 'Invalid bowl team'; end if;
  end loop;
  return null;
end;$function$
;

CREATE OR REPLACE FUNCTION public.validate_cfb_postseason_entry()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare v_count integer; v_total integer;
begin
  if tg_op='UPDATE' and old.bowl_locked_at is not null and
     (((new.season_key < 2026) and new.bowl_picks is distinct from old.bowl_picks) or new.bowl_allocations is distinct from old.bowl_allocations or
      new.dead_hand is distinct from old.dead_hand or new.bowl_locked_at is distinct from old.bowl_locked_at) then
    raise exception 'Bowl Board is already locked';
  end if;
  if tg_op='UPDATE' and old.cfp_locked_at is not null and
     ((new.season_key < 2026 and new.cfp_picks is distinct from old.cfp_picks) or new.cfp_locked_at is distinct from old.cfp_locked_at) then
    raise exception 'CFP bracket is already locked';
  end if;
  if new.bowl_locked_at is not null then
    if not exists(select 1 from public.leagues where id=new.league_id and sport_id='cfb' and current_week>=regular_season_weeks+2) then
      raise exception 'Bowl Mania is sealed';
    end if;
    if new.season_key >= 2026 then
      if new.bowl_picks = '{}' or (new.dead_hand and
        (select count(*) from jsonb_object_keys(new.bowl_picks)) <> 25) then
        raise exception 'Choose your bowl picks before confirming';
      end if;
    else
      select count(*),coalesce(sum(value::integer),0) into v_count,v_total from jsonb_each_text(new.bowl_allocations);
      if v_count<>25 or v_total<>100 or exists(select 1 from jsonb_each_text(new.bowl_allocations) where value::integer<1) or
         (select count(*) from jsonb_object_keys(new.bowl_picks))<>25 or
         (select array_agg(key order by key) from jsonb_each(new.bowl_picks)) is distinct from
         (select array_agg(key order by key) from jsonb_each(new.bowl_allocations)) then
        raise exception 'Bowl Board requires 25 picks and positive allocations totaling 100';
      end if;
    end if;
  end if;
  if new.season_key < 2026 and new.cfp_locked_at is not null and (select count(*) from jsonb_object_keys(new.cfp_picks))<>11 then
    raise exception 'CFP bracket requires 11 picks';
  end if;
  if new.cfp_locked_at is not null and not exists(
    select 1 from public.leagues where id=new.league_id and sport_id='cfb' and current_week>=regular_season_weeks+2
  ) then raise exception 'CFP is sealed'; end if;
  new.updated_at=now();
  return new;
end;$function$
;

create function public.check_cfp_kickoffs() returns trigger language plpgsql
set search_path=public,pg_temp as $$
declare
  previous jsonb := '{}'; seeds jsonb; winners jsonb; path jsonb;
  changed record; matchup record;
begin
  if new.season_key<2026 then return new; end if;
  if tg_op='UPDATE' then previous:=old.cfp_picks; end if;
  if previous=new.cfp_picks then return new; end if;
  select s.cfp_seeds,coalesce(r.cfp_results,'{}') into strict seeds,winners
    from public.cfb_postseason_slates s left join public.cfb_postseason_results r using(league_id,season_key)
    where s.league_id=new.league_id and s.season_key=new.season_key;
  path:=new.cfp_picks || winners;
  for changed in
    select k, t.kickoff from jsonb_object_keys(previous || new.cfp_picks) k
    left join public.cfb_playoff_schedule t on t.season_key=new.season_key and t.game_id=k
    where previous->k is distinct from new.cfp_picks->k
  loop
    if changed.kickoff is null then raise exception 'Kickoff unavailable'; end if;
    if changed.kickoff<=clock_timestamp() or winners ? changed.k then
      raise exception 'this game is locked due to kickoff';
    end if;
  end loop;
  for matchup in select * from (values
    ('r1a',seeds->>4,seeds->>11), ('r1b',seeds->>7,seeds->>8),
    ('r1c',seeds->>6,seeds->>9), ('r1d',seeds->>5,seeds->>10),
    ('q1',seeds->>3,path->>'r1a'), ('q2',seeds->>0,path->>'r1b'),
    ('q3',seeds->>1,path->>'r1c'), ('q4',seeds->>2,path->>'r1d'),
    ('s1',path->>'q1',path->>'q2'), ('s2',path->>'q3',path->>'q4'),
    ('final',path->>'s1',path->>'s2')
  ) as games(id,a,b) loop

    if previous->matchup.id is distinct from new.cfp_picks->matchup.id and
       new.cfp_picks ? matchup.id and (new.cfp_picks->>matchup.id in (matchup.a,matchup.b)) is not true
      then raise exception 'Invalid team for %',matchup.id; end if;
  end loop;
  return new;
end;$$;
create trigger check_cfp_kickoffs before insert or update of cfp_picks on public.cfb_postseason_entries
for each row execute function public.check_cfp_kickoffs();

CREATE OR REPLACE FUNCTION public.save_cfb_bracket(p_league_id uuid, p_season_key integer, p_picks jsonb, p_lock boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  player uuid := auth.uid();
  saved public.cfb_postseason_entries%rowtype;
begin
  if player is null then raise exception 'Sign in to save your bracket'; end if;
  if jsonb_typeof(p_picks) is distinct from 'object' then raise exception 'Invalid picks'; end if;
  insert into public.cfb_postseason_entries(league_id,user_id,season_key)
    values(p_league_id,player,p_season_key) on conflict do nothing;
  update public.cfb_postseason_entries set cfp_picks=p_picks,
    cfp_locked_at=coalesce(cfp_locked_at,case when p_lock then now() end)
    where league_id=p_league_id and user_id=player and season_key=p_season_key
    returning * into strict saved;
  return jsonb_build_object('picks',saved.cfp_picks,'locked_at',saved.cfp_locked_at);
end;
$function$;
