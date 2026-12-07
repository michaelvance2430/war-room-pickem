-- Production CFB handoff: scoring Championship Saturday must open Bowl Selection.
-- Old trigger stopped when current_week > regular_season_weeks, so scoring the
-- conference championship week (regular_season_weeks + 1) could never reach
-- Bowl Mania (regular_season_weeks + 2) without a manual database repair.
-- Keep the NFL cut unchanged and leave later postseason advancement to its
-- dedicated scoring workflow. Idempotent on rescoring: never rewind a league.

create or replace function public.advance_league_after_week_score()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  update public.leagues
  set current_week = greatest(current_week, new.week_number + 1)
  where id = new.league_id
    and new.week_number <= regular_season_weeks +
      case when lower(coalesce(sport_id, 'cfb')) = 'cfb' then 1 else 0 end
    and current_week <= regular_season_weeks +
      case when lower(coalesce(sport_id, 'cfb')) = 'cfb' then 1 else 0 end;
  return new;
end;
$function$;

-- Existing trigger trg_advance_league_after_week_score calls this function
-- after week_results INSERT or UPDATE OF scored_at. No trigger recreation needed.
