-- Release with the native 30-game card builder. Existing picks and card sizes are preserved.
ALTER TABLE public.pick_games DROP CONSTRAINT pick_games_confidence_check;
ALTER TABLE public.pick_games ADD CONSTRAINT pick_games_confidence_check CHECK (confidence BETWEEN 1 AND 30);
CREATE OR REPLACE FUNCTION public.publish_week_card_atomic(p_league_id uuid, p_week_number integer, p_games jsonb, p_prop_question text, p_prop_option_a text, p_prop_option_b text, p_prop_points integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_card_id uuid;
  v_game_count integer;
  v_expected_count integer;
  v_sport_id text;
  v_games jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.is_league_ops(p_league_id) then
    raise exception 'Commissioner or deputy required';
  end if;
  if p_week_number < 0 or p_week_number > 99 then raise exception 'Invalid week'; end if;
  if coalesce(btrim(p_prop_question),'')='' or coalesce(btrim(p_prop_option_a),'')=''
     or coalesce(btrim(p_prop_option_b),'')='' or p_prop_option_a=p_prop_option_b then
    raise exception 'Complete the weekly prop';
  end if;
  if p_prop_points < 0 or p_prop_points > 25 then raise exception 'Invalid prop points'; end if;
  select lower(coalesce(sport_id, 'cfb')) into v_sport_id
  from public.leagues where id = p_league_id;
  if v_sport_id is null then raise exception 'League not found'; end if;
  if jsonb_typeof(p_games)<>'array' then raise exception 'Games payload must be an array'; end if;
  select count(*) into v_game_count from jsonb_array_elements(p_games);
  if v_sport_id in ('cfb','nfl','cbb','ncaam','ncaaw') then
    if v_game_count < (case when v_sport_id in ('cbb','ncaam','ncaaw') then 10 else 5 end) or v_game_count > 30 then
      raise exception 'Select between % and 30 games', case when v_sport_id in ('cbb','ncaam','ncaaw') then 10 else 5 end;
    end if;
    v_expected_count := v_game_count;
  else
    v_expected_count := 5;
    if v_game_count <> v_expected_count then raise exception 'Select exactly % games', v_expected_count; end if;
  end if;

  if exists (
    select 1 from jsonb_to_recordset(p_games) as g(
      sort_order integer, away_team text, home_team text, spread numeric,
      favorite text, start_time text, bookmaker text, away_rank integer, home_rank integer
    )
    where g.sort_order is null or g.sort_order<0 or g.sort_order>=v_expected_count
       or coalesce(btrim(g.away_team),'')='' or coalesce(btrim(g.home_team),'')=''
       or g.away_team=g.home_team or g.spread is null
       or mod(abs(g.spread), 1) <> 0.5
       or g.favorite is null or g.favorite not in ('home','away')
       or coalesce(btrim(g.start_time),'')=''
  ) then raise exception 'Every game needs valid teams, a half-point spread, favorite, and kickoff'; end if;
  if (select count(distinct g.sort_order) from jsonb_to_recordset(p_games) as g(sort_order integer))<>v_expected_count then
    raise exception 'Game order must be unique';
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_games) as g(start_time text)
    where g.start_time::timestamptz <= clock_timestamp()
  ) then raise exception 'Cannot publish a game after kickoff'; end if;

  perform pg_advisory_xact_lock(
    hashtextextended(p_league_id::text || ':' || p_week_number::text, 0)
  );
  select id into v_card_id from public.week_cards
  where league_id=p_league_id and week_number=p_week_number for update;

  if v_card_id is not null and exists (
    select 1 from public.picks where league_id=p_league_id and week_number=p_week_number
  ) then raise exception 'Card is locked because player picks already exist'; end if;
  if exists (
    select 1 from public.week_results where league_id=p_league_id and week_number=p_week_number
  ) then raise exception 'Card is locked because the week is scored'; end if;

  if v_card_id is null then
    insert into public.week_cards(
      league_id,week_number,prop_question,prop_option_a,prop_option_b,prop_points,published_at
    ) values (
      p_league_id,p_week_number,btrim(p_prop_question),btrim(p_prop_option_a),
      btrim(p_prop_option_b),p_prop_points,clock_timestamp()
    ) returning id into v_card_id;
  else
    update public.week_cards set
      prop_question=btrim(p_prop_question),prop_option_a=btrim(p_prop_option_a),
      prop_option_b=btrim(p_prop_option_b),prop_points=p_prop_points,
      published_at=clock_timestamp()
    where id=v_card_id;
    delete from public.card_games where week_card_id=v_card_id;
  end if;

  insert into public.card_games(
    week_card_id,sort_order,away_team,home_team,spread,favorite,start_time,
    bookmaker,away_rank,home_rank
  )
  select v_card_id,g.sort_order,btrim(g.away_team),btrim(g.home_team),g.spread,
         g.favorite,g.start_time,nullif(btrim(g.bookmaker),''),g.away_rank,g.home_rank
  from jsonb_to_recordset(p_games) as g(
    sort_order integer, away_team text, home_team text, spread numeric,
    favorite text, start_time text, bookmaker text, away_rank integer, home_rank integer
  );

  update public.leagues set current_week=p_week_number where id=p_league_id;
  select jsonb_agg(jsonb_build_object('id',id,'sort_order',sort_order) order by sort_order)
    into v_games from public.card_games where week_card_id=v_card_id;
  return jsonb_build_object('week_card_id',v_card_id,'games',v_games);
end;
$function$;


CREATE OR REPLACE FUNCTION public.save_week_picks_atomic(p_league_id uuid, p_week_number integer, p_picks jsonb, p_best_bet_game_id uuid, p_prop_choice text, p_is_chaos boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid();
  v_card public.week_cards%rowtype;
  v_league public.leagues%rowtype;
  v_pick_id uuid;
  v_existing_locked_at timestamptz;
  v_existing_is_chaos boolean := false;
  v_authorizing_weapon boolean := false;
  v_game_count integer;
  v_expected_count integer;
  v_payload_count integer;
  v_weapon_uses integer := 0;
  v_bad_weapon_picks integer := 0;
  v_first_kickoff timestamptz;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;

  if not exists (
    select 1 from public.memberships
    where league_id = p_league_id and user_id = v_uid
  ) then
    raise exception 'League membership required';
  end if;

  select * into v_league from public.leagues where id = p_league_id;
  if not found then raise exception 'League not found'; end if;

  select * into v_card
  from public.week_cards
  where league_id = p_league_id and week_number = p_week_number
  for share;

  if not found or v_card.published_at is null then
    raise exception 'Published week card not found';
  end if;

  if exists (
    select 1 from public.week_results
    where league_id = p_league_id and week_number = p_week_number
  ) then
    raise exception 'This week has already been scored';
  end if;

  select count(*), min(nullif(start_time, '')::timestamptz)
    into v_game_count, v_first_kickoff
  from public.card_games
  where week_card_id = v_card.id;

  if v_card.card_kind = 'conference_championship' then
    v_expected_count := 4;
    if v_game_count <> 4 then raise exception 'Week card must contain exactly 4 games'; end if;
  elsif lower(v_league.sport_id) in ('cfb','nfl','cbb','ncaam','ncaaw') then
    if v_game_count < (case when lower(v_league.sport_id) in ('cbb','ncaam','ncaaw') then 10 else 5 end) or v_game_count > 30 then
      raise exception 'Week card game count is outside the supported range';
    end if;
    v_expected_count := v_game_count;
  else
    v_expected_count := 5;
    if v_game_count <> 5 then raise exception 'Week card must contain exactly 5 games'; end if;
  end if;
  if v_first_kickoff is null then
    raise exception 'Week card kickoff time is missing';
  end if;
  if clock_timestamp() >= v_first_kickoff then
    raise exception 'Card is frozen. First kickoff has passed';
  end if;

  if jsonb_typeof(p_picks) <> 'array' then
    raise exception 'Picks payload must be an array';
  end if;
  select count(*) into v_payload_count from jsonb_array_elements(p_picks);
  if v_payload_count <> v_game_count then
    raise exception 'Pick every game exactly once';
  end if;
  if p_best_bet_game_id is null then
    raise exception 'Mark one Best Bet';
  end if;
  if v_card.card_kind = 'conference_championship' then
    if p_prop_choice is not null or v_card.prop_question is not null or v_card.prop_points <> 0 then
      raise exception 'Championship Week does not use a prop';
    end if;
  elsif p_prop_choice is null or p_prop_choice not in (v_card.prop_option_a, v_card.prop_option_b) then
    raise exception 'Choose a valid weekly prop';
  end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_picks) as x(game_id uuid, side text, confidence integer, locked_spread numeric, locked_favorite text)
    where x.game_id is null
       or x.side is null or x.side not in ('home', 'away')
       or x.confidence is null or x.confidence < 1 or x.confidence > v_game_count
  ) then
    raise exception 'Invalid pick payload';
  end if;

  if (
    select count(distinct x.game_id)
    from jsonb_to_recordset(p_picks) as x(game_id uuid)
  ) <> v_game_count or exists (
    select 1
    from jsonb_to_recordset(p_picks) as x(game_id uuid)
    left join public.card_games cg on cg.id=x.game_id and cg.week_card_id=v_card.id
    where cg.id is null
  ) then
    raise exception 'Picks do not match this week card';
  end if;

  if (
    select count(distinct x.confidence)
    from jsonb_to_recordset(p_picks) as x(confidence integer)
  ) <> v_game_count then
    raise exception 'Use each confidence exactly once';
  end if;

  if not exists (
    select 1 from jsonb_to_recordset(p_picks) as x(game_id uuid)
    where x.game_id = p_best_bet_game_id
  ) then
    raise exception 'Best Bet must be one of this week''s games';
  end if;

  select id, locked_at, is_chaos
    into v_pick_id, v_existing_locked_at, v_existing_is_chaos
  from public.picks
  where league_id=p_league_id and user_id=v_uid and week_number=p_week_number
  for update;

  if coalesce(v_existing_is_chaos, false) then
    raise exception 'Authorized weapon cards are sealed and cannot be edited';
  end if;

  if coalesce(p_is_chaos, false) then
    if v_card.card_kind = 'conference_championship' then
      raise exception 'Hellfire is not available during Championship Week';
    end if;
    if lower(v_league.sport_id) not in ('cfb','nfl','cbb','ncaam','ncaaw') then
      raise exception 'This regular-season weapon is not available in this sport';
    end if;
    if p_week_number > v_league.regular_season_weeks then
      raise exception 'Regular-season catch-up weapons cannot be used in the postseason';
    end if;

    -- Serialize this player's weapon authorizations across every week so two
    -- simultaneous requests cannot both observe a remaining use.
    perform pg_advisory_xact_lock(
      hashtextextended('regular-weapon:' || p_league_id::text || ':' || v_uid::text, 0)
    );

    select count(*) into v_weapon_uses
    from public.picks
    where league_id = p_league_id
      and user_id = v_uid
      and is_chaos;
    if v_weapon_uses >= 2 then
      raise exception 'Both regular-season weapon authorizations have already been used';
    end if;

    with expected as (
      select cg.id,
             case when lower(cg.favorite) = 'away' then 'away' else 'home' end side,
             row_number() over (order by abs(cg.spread), cg.id::text)::integer confidence
      from public.card_games cg
      where cg.week_card_id = v_card.id
    ), supplied as (
      select * from jsonb_to_recordset(p_picks)
        as x(game_id uuid, side text, confidence integer)
    )
    select count(*) into v_bad_weapon_picks
    from supplied s join expected e on e.id = s.game_id
    where s.side <> e.side or s.confidence <> e.confidence;

    if v_bad_weapon_picks > 0
       or p_prop_choice <> v_card.prop_option_a
       or p_best_bet_game_id <> (
         select cg.id from public.card_games cg
         where cg.week_card_id = v_card.id
         order by abs(cg.spread) desc, cg.id::text desc limit 1
       ) then
      raise exception 'Catch-up weapon card must match the server targeting plan';
    end if;
  end if;
  v_authorizing_weapon := coalesce(p_is_chaos, false) and not coalesce(v_existing_is_chaos, false);

  if v_pick_id is null then
    insert into public.picks (
      league_id,user_id,week_number,prop_choice,best_bet_game_id,locked_at,is_chaos
    ) values (
      p_league_id,v_uid,p_week_number,p_prop_choice,p_best_bet_game_id,clock_timestamp(),coalesce(p_is_chaos,false)
    ) returning id, locked_at into v_pick_id, v_existing_locked_at;
  else
    update public.picks set
      prop_choice=p_prop_choice,
      best_bet_game_id=p_best_bet_game_id,
      is_chaos=is_chaos or coalesce(p_is_chaos,false),
      updated_at=clock_timestamp()
    where id=v_pick_id;
    delete from public.pick_games where pick_id=v_pick_id;
  end if;

  insert into public.pick_games (
    pick_id,card_game_id,side,confidence,is_best_bet,locked_spread,locked_favorite
  )
  select v_pick_id,x.game_id,x.side,x.confidence,
         x.game_id=p_best_bet_game_id,cg.spread,cg.favorite
  from jsonb_to_recordset(p_picks) as x(game_id uuid, side text, confidence integer)
  join public.card_games cg on cg.id=x.game_id and cg.week_card_id=v_card.id;

  if v_authorizing_weapon then
    insert into public.weapon_service_events(
      user_id,league_id,league_name,sport_id,season_year,week_number,
      weapon_type,phase,source_event_id,decisions_changed,fact_payload
    ) values (
      v_uid,p_league_id,v_league.name,lower(v_league.sport_id),extract(year from now())::integer,p_week_number,
      case
        when lower(v_league.sport_id)='nfl' then 'jdam'
        when lower(v_league.sport_id) in ('cbb','ncaam','ncaaw') then 'hellfire'
        else 'tactical_nuke'
      end,
      'regular_season','regular-weapon-'||p_league_id||'-'||v_uid||'-'||p_week_number,v_game_count,
      jsonb_build_object(
        'bonusPercent',100,
        'selectionMode','posted_favorites','penaltyPoints',0
      )
    ) on conflict(source_event_id) do nothing;
  end if;

  return jsonb_build_object(
    'pick_id',v_pick_id,
    'locked_at',v_existing_locked_at,
    'first_save',not exists (
      select 1 from public.picks p
      where p.id=v_pick_id and p.created_at < p.updated_at
    )
  );
end;
$function$;
