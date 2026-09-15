-- Build 34: owner deletion finishes without depending on another person's action.
alter table public.leagues add column if not exists archived_at timestamptz;

-- All membership insertion routes, including old clients and direct joins.
create or replace function private.prevent_archived_league_join()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_archived timestamptz;
begin
  select archived_at into v_archived from public.leagues where id = new.league_id for share;
  if v_archived is not null then raise exception 'This league has been archived'; end if;
  return new;
end;
$$;
revoke all on function private.prevent_archived_league_join() from public, anon, authenticated;
create trigger prevent_archived_league_join before insert or update of league_id on public.memberships
for each row execute function private.prevent_archived_league_join();

CREATE OR REPLACE FUNCTION public.begin_account_deletion(p_user_id uuid, p_operation_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_existing private.account_deletion_operations%rowtype;
  v_room record;
  v_successor uuid;
begin
  if p_user_id is null or p_operation_id is null then
    raise exception 'User and operation ids are required';
  end if;

  perform 1 from public.profiles where id = p_user_id for update;
  if not found then raise exception 'Profile not found'; end if;

  select * into v_existing
  from private.account_deletion_operations
  where target_user_id = p_user_id
    and status not in ('complete', 'failed')
  order by requested_at desc
  limit 1;

  if v_existing.id is not null then p_operation_id := v_existing.id; end if;

  insert into private.account_deletion_operations (id, target_user_id, requested_by, status)
  values (p_operation_id, p_user_id, p_user_id, 'revoking_sessions')
  on conflict (id) do update set status = excluded.status, updated_at = now();

  for v_room in select id from public.leagues
    where commissioner_id = p_user_id and archived_at is null order by id for update
  loop
    v_successor := null;
    select m.user_id into v_successor
    from public.memberships m join public.profiles p on p.id = m.user_id
    where m.league_id = v_room.id and m.user_id <> p_user_id
      and coalesce(m.is_bot, false) = false and p.account_state = 'active'
    order by coalesce(m.is_deputy, false) desc, m.joined_at, m.user_id
    limit 1 for update of m, p;

    if v_successor is not null then
      update public.memberships set role = 'player', is_deputy = false
        where league_id = v_room.id and user_id = p_user_id;
      update public.memberships set role = 'commissioner', is_deputy = false
        where league_id = v_room.id and user_id = v_successor;
      update public.leagues set commissioner_id = v_successor where id = v_room.id;
    else
      -- Keep competitive history under the redacted profile; close every entry route.
      update public.leagues set archived_at = now(), is_open = false,
        lobby_visibility = 'hidden', accept_join_requests = false,
        open_room_nudge_pending = false, open_room_nudge_left_name = null,
        open_room_nudge_at = null
      where id = v_room.id;
    end if;
  end loop;

  update public.profiles
  set account_state = 'deletion_in_progress'
  where id = p_user_id and account_state <> 'deleted';

  return jsonb_build_object(
    'ok', true,
    'stage', 'revoking_sessions',
    'operationId', p_operation_id
  );
end;
$function$;

revoke all on function public.begin_account_deletion(uuid,uuid) from public, anon, authenticated;
grant execute on function public.begin_account_deletion(uuid,uuid) to service_role;

CREATE OR REPLACE FUNCTION public.redact_account_data(p_user_id uuid, p_operation_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_name text;
  v_state text;
  v_operation_status text;
begin
  select status into v_operation_status
  from private.account_deletion_operations
  where id = p_operation_id and target_user_id = p_user_id
  for update;
  if v_operation_status is null then raise exception 'Deletion operation not found'; end if;
  if v_operation_status = 'complete' then
    return jsonb_build_object('ok', true, 'stage', 'complete', 'operationId', p_operation_id);
  end if;

  select display_name, account_state into v_name, v_state
  from public.profiles where id = p_user_id for update;
  if v_state is null then raise exception 'Profile not found'; end if;
  if exists (select 1 from public.leagues where commissioner_id = p_user_id and archived_at is null) then
    update private.account_deletion_operations
      set status = 'blocked_commissioner', updated_at = now()
      where id = p_operation_id;
    raise exception 'Pass the Keys before deleting this account';
  end if;

  update private.account_deletion_operations
  set status = 'deleting_private_data',
      attempt_count = attempt_count + 1,
      started_at = coalesce(started_at, now()),
      updated_at = now(),
      error_code = null
  where id = p_operation_id;

  -- Private/noncompetitive rows.
  if to_regclass('public.locker_message_reactions') is not null then
    execute 'delete from public.locker_message_reactions where user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.locker_messages') is not null then
    execute 'delete from public.locker_messages where user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.announcement_reads') is not null then
    execute 'delete from public.announcement_reads where user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.profile_favorite_teams') is not null then
    execute 'delete from public.profile_favorite_teams where user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.player_blocks') is not null then
    execute 'delete from public.player_blocks where blocker_id = $1 or blocked_id = $1' using p_user_id;
  end if;
  if to_regclass('public.player_reports') is not null then
    -- Reports authored by the departing player are private identity data.
    -- Reports about them remain as staff safety records against [REDACTED].
    execute 'delete from public.player_reports where reporter_id = $1' using p_user_id;
    execute 'update public.player_reports set resolved_by = null where resolved_by = $1' using p_user_id;
  end if;

  update private.account_deletion_operations
  set status = 'redacting_history', updated_at = now()
  where id = p_operation_id;

  -- Denormalized identity attached to preserved history.
  update public.memberships
    set display_name_override = null
    where user_id = p_user_id;
  if to_regclass('public.league_trophies') is not null then
    execute 'update public.league_trophies set winner_name = ''[REDACTED]'' where winner_user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.egg_milestone_flexes') is not null then
    execute 'update public.egg_milestone_flexes set finder_name = ''[REDACTED]'' where finder_user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.museum_allegiance_snapshots') is not null then
    execute 'update public.museum_allegiance_snapshots set display_name_snapshot = ''[REDACTED]'' where user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.museum_event_participants') is not null then
    execute 'update public.museum_event_participants set display_name_snapshot = ''[REDACTED]'' where user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.museum_events') is not null then
    execute 'update public.museum_events set fact_payload = private.redact_jsonb_text(fact_payload, $1) where fact_payload::text like ''%'' || $1 || ''%''' using v_name;
  end if;
  if to_regclass('public.gazette_editions') is not null then
    execute 'update public.gazette_editions set payload = private.redact_jsonb_text(payload, $1) where payload::text like ''%'' || $1 || ''%''' using v_name;
  end if;
  if to_regclass('public.platform_odds_api_usage') is not null then
    execute 'update public.platform_odds_api_usage set user_id = null where user_id = $1' using p_user_id;
  end if;
  if to_regclass('public.platform_status') is not null then
    execute 'update public.platform_status set updated_by = null where updated_by = $1' using p_user_id;
  end if;

  update public.leagues
  set open_room_nudge_left_name = null,
      open_room_nudge_pending = false,
      open_room_nudge_at = null
  where open_room_nudge_left_name = v_name;

  -- Birthday is deliberately immutable through normal account/profile paths.
  -- Permanent service-side redaction is the one authorized exception.
  perform set_config('app.bypass_birthday_lock', '1', true);

  update public.profiles
  set display_name = '[REDACTED]',
      avatar_url = null,
      equipped_border_id = null,
      equipped_title_id = null,
      last_seen_at = null,
      birthday_mmdd = null,
      birthday_locked_at = null,
      account_state = 'deleted',
      deleted_at = coalesce(deleted_at, now())
  where id = p_user_id;

  update private.account_deletion_operations
  set status = 'deleting_auth_user', updated_at = now()
  where id = p_operation_id;

  return jsonb_build_object(
    'ok', true,
    'stage', 'deleting_auth_user',
    'operationId', p_operation_id
  );
exception when others then
  update private.account_deletion_operations
  set status = 'failed', error_code = sqlstate, updated_at = now()
  where id = p_operation_id;
  return jsonb_build_object(
    'ok', false,
    'stage', 'failed',
    'errorCode', sqlstate,
    'operationId', p_operation_id
  );
end;
$function$;

revoke all on function public.redact_account_data(uuid,uuid) from public, anon, authenticated;
grant execute on function public.redact_account_data(uuid,uuid) to service_role;
notify pgrst, 'reload schema';

