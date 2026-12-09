create or replace function public.validate_cfb_postseason_entry() returns trigger
language plpgsql security invoker set search_path=public,pg_temp as $function$
declare v_count integer; v_total integer;
begin
  if tg_op='UPDATE' and old.bowl_locked_at is not null and
     (new.bowl_picks is distinct from old.bowl_picks or new.bowl_allocations is distinct from old.bowl_allocations or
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
      if not exists (
        select 1 from public.cfb_postseason_slates s
        where s.league_id=new.league_id and s.season_key=new.season_key
          and (select count(*) from jsonb_object_keys(new.bowl_picks))=25
          and not exists(select from jsonb_array_elements(s.bowl_games) g
            where coalesce(new.bowl_picks->>(g->>'id'),'') not in (g->>'home',g->>'away'))
      ) then raise exception 'Choose one of the two teams in all 25 bowls'; end if;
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
