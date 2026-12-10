create or replace function public.validate_cfb_postseason_entry() returns trigger
language plpgsql security invoker set search_path=public,pg_temp as $function$
declare v_count integer; v_total integer;
begin
  if tg_op='UPDATE' and old.bowl_locked_at is not null and
     (((new.season_key < 2026 or old.dead_hand) and new.bowl_picks is distinct from old.bowl_picks) or new.bowl_allocations is distinct from old.bowl_allocations or
      new.dead_hand is distinct from old.dead_hand or new.bowl_locked_at is distinct from old.bowl_locked_at) then
    raise exception 'Bowl Board is already locked';
  end if;
  if tg_op='UPDATE' and old.cfp_locked_at is not null and
     (new.cfp_picks is distinct from old.cfp_picks or new.cfp_locked_at is distinct from old.cfp_locked_at) then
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
  if new.cfp_locked_at is not null and (select count(*) from jsonb_object_keys(new.cfp_picks))<>11 then
    raise exception 'CFP bracket requires 11 picks';
  end if;
  if new.cfp_locked_at is not null and not exists(
    select 1 from public.leagues where id=new.league_id and sport_id='cfb' and current_week>=regular_season_weeks+2
  ) then raise exception 'CFP is sealed'; end if;
  new.updated_at=now();
  return new;
end;$function$;

-- AFTER validation sees the final row on both INSERT and ON CONFLICT UPDATE.
create or replace function public.check_bowl_kickoffs() returns trigger
language plpgsql security invoker set search_path=public,pg_temp as $$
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
    if changed.kickoff <= clock_timestamp() then raise exception '% has kicked off', changed.game->>'name'; end if;
    if new.bowl_picks ? changed.k and coalesce(new.bowl_picks->>changed.k,'') not in
      (changed.game->>'away',changed.game->>'home') then raise exception 'Invalid bowl team'; end if;
  end loop;
  return null;
end;$$;
revoke all on function public.check_bowl_kickoffs() from public,anon,authenticated;
create trigger check_bowl_kickoffs after insert or update of bowl_picks on public.cfb_postseason_entries
for each row execute function public.check_bowl_kickoffs();

create function public.confirm_cfb_bowl_picks(p_league_id uuid,p_season_key integer,p_changes jsonb)
returns jsonb language plpgsql security invoker set search_path=public,pg_temp as $$
declare uid uuid := auth.uid(); saved jsonb;
begin
  if jsonb_typeof(p_changes) is distinct from 'object' or p_changes='{}' then
    raise exception 'Choose a team first';
  end if;
  insert into public.cfb_postseason_entries(league_id,season_key,user_id)
    values(p_league_id,p_season_key,uid) on conflict do nothing;
  update public.cfb_postseason_entries set bowl_picks=bowl_picks || p_changes,
    bowl_locked_at=coalesce(bowl_locked_at,now())
    where league_id=p_league_id and season_key=p_season_key and user_id=uid returning bowl_picks into strict saved;
  return saved;
end;$$;
revoke all on function public.confirm_cfb_bowl_picks(uuid,integer,jsonb) from public,anon;
grant execute on function public.confirm_cfb_bowl_picks(uuid,integer,jsonb) to authenticated;
