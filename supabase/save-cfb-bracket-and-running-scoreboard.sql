create or replace function public.save_cfb_bracket(
  p_league_id uuid, p_season_key integer, p_picks jsonb, p_lock boolean
) returns jsonb language plpgsql security invoker set search_path=public,pg_temp as $$
declare
  player uuid := auth.uid();
  saved public.cfb_postseason_entries%rowtype;
  seeds jsonb;
  matchup record;
begin
  if player is null then raise exception 'Sign in to save your bracket'; end if;
  select cfp_seeds into strict seeds from public.cfb_postseason_slates
    where league_id=p_league_id and season_key=p_season_key;
  if jsonb_typeof(p_picks) is distinct from 'object' or jsonb_array_length(seeds)<>12
    then raise exception 'Invalid bracket'; end if;
  for matchup in select * from (values
    ('r1a',seeds->>4,seeds->>11), ('r1b',seeds->>7,seeds->>8),
    ('r1c',seeds->>6,seeds->>9), ('r1d',seeds->>5,seeds->>10),
    ('q1',seeds->>3,p_picks->>'r1a'), ('q2',seeds->>0,p_picks->>'r1b'),
    ('q3',seeds->>1,p_picks->>'r1c'), ('q4',seeds->>2,p_picks->>'r1d'),
    ('s1',p_picks->>'q1',p_picks->>'q2'), ('s2',p_picks->>'q3',p_picks->>'q4'),
    ('final',p_picks->>'s1',p_picks->>'s2')
  ) as games(id,a,b) loop
    if p_lock and not (p_picks ? matchup.id) then raise exception 'Complete all 11 CFP games first'; end if;
    if p_picks ? matchup.id and (p_picks->>matchup.id in (matchup.a,matchup.b)) is not true
      then raise exception 'Invalid team for %',matchup.id; end if;
  end loop;
  if p_picks - array['r1a','r1b','r1c','r1d','q1','q2','q3','q4','s1','s2','final'] <> '{}'
    then raise exception 'Unknown CFP game'; end if;
  insert into public.cfb_postseason_entries(league_id,user_id,season_key)
    values(p_league_id,player,p_season_key) on conflict do nothing;
  select * into strict saved from public.cfb_postseason_entries
    where league_id=p_league_id and user_id=player and season_key=p_season_key for update;
  if saved.cfp_locked_at is null then
    update public.cfb_postseason_entries set cfp_picks=p_picks,
      cfp_locked_at=case when p_lock then now() end
      where league_id=p_league_id and user_id=player and season_key=p_season_key
      returning * into strict saved;
  elsif saved.cfp_picks<>p_picks or not p_lock then
    raise exception 'CFP bracket already locked. Reload to see the saved picks.';
  end if;
  return jsonb_build_object('picks',saved.cfp_picks,'locked_at',saved.cfp_locked_at);
end;
$$;
revoke all on function public.save_cfb_bracket(uuid,integer,jsonb,boolean) from public,anon;
grant execute on function public.save_cfb_bracket(uuid,integer,jsonb,boolean) to authenticated;

-- Preserve final-only entry columns used for season closeout.
create or replace function public.get_cfb_postseason_scoreboard(p_league_id uuid, p_season_key integer)
returns table(user_id uuid,bowl_score integer,cfp_score integer,postseason_total integer)
language plpgsql security definer set search_path=public,pg_temp as $$
begin
  if auth.uid() is null or not public.is_league_member(p_league_id) then
    raise exception 'League membership required';
  end if;
  return query
  with scores as (
    select e.user_id as player,
      coalesce(e.bowl_score, case when e.season_key>=2026 and e.bowl_locked_at is not null
        and r.bowl_results <> '{}'::jsonb then
        (select count(*)::integer * 4 from jsonb_each_text(r.bowl_results) b
         where b.value <> 'PUSH' and e.bowl_picks->>b.key=b.value) end) as bowls,
      coalesce(e.cfp_score, case when e.season_key>=2026 and e.cfp_locked_at is not null
        and r.cfp_results <> '{}'::jsonb then
        (select coalesce(sum(case when c.key like 'r1%' then 1 when c.key like 'q%' then 2
          when c.key like 's%' then 4 when c.key='final' then 8 else 0 end),0)::integer
         from jsonb_each_text(r.cfp_results) c where e.cfp_picks->>c.key=c.value) end) as bracket
    from public.cfb_postseason_entries e
    left join public.cfb_postseason_results r using(league_id,season_key)
    where e.league_id=p_league_id and e.season_key=p_season_key
      and (e.bowl_locked_at is not null or e.cfp_locked_at is not null)
  )
  select player,bowls,bracket,coalesce(bowls,0)+coalesce(bracket,0)
  from scores order by 4 desc,1;
end;
$$;
