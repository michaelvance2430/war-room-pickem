-- Apply the existing mute rule to text posts and replies as well as reactions/photos.
create policy "Unmuted members post locker"
on public.locker_messages as restrictive for insert to authenticated
with check (exists (
  select 1 from public.memberships m
  where m.league_id = locker_messages.league_id
    and m.user_id = (select auth.uid())
    and coalesce(m.locker_muted, false) = false
));

