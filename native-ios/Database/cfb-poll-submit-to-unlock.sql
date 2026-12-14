-- Ballot submission and room-wide reads go through the membership-checked
-- cfb-polls service. Direct client reads expose only the caller's own ballot.
-- Existing votes are preserved. No deadlines or votes are rewritten.
begin;
drop policy if exists "Members read own or revealed CFB ballots" on public.cfb_member_ballots;
drop policy if exists "Members read own CFB ballot" on public.cfb_member_ballots;
create policy "Members read own CFB ballot"
on public.cfb_member_ballots for select to authenticated
using (public.is_league_member(league_id) and (select auth.uid()) = user_id);
drop policy if exists "Members file own CFB ballot" on public.cfb_member_ballots;
drop policy if exists "Members update own CFB ballot" on public.cfb_member_ballots;
revoke insert, update, delete, truncate, references, trigger on public.cfb_member_ballots from authenticated;
comment on table public.cfb_member_ballots is
  'Final-on-submission weekly Top 12 ballots. cfb-polls unlocks member results only for callers who submitted in the same league, season and week.';
commit;
