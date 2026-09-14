-- Held for the next native release. Deploy before distributing that build.
-- Additive: existing clients can continue reading and writing text posts.
alter table public.locker_messages
  add column if not exists reply_to_id uuid,
  add column if not exists image_path text;

create unique index if not exists locker_messages_league_id_id
  on public.locker_messages (league_id, id);
create index if not exists locker_messages_reply_to_id
  on public.locker_messages (reply_to_id) where reply_to_id is not null;

alter table public.locker_messages
  add constraint locker_reply_same_league foreign key (league_id, reply_to_id)
    references public.locker_messages (league_id, id) on delete set null (reply_to_id),
  add constraint locker_reply_not_self check (reply_to_id is null or reply_to_id <> id),
  add constraint locker_photo_owned_path check (
    image_path is null or image_path ~ (
      '^' || league_id::text || '/' || user_id::text ||
      '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
    )
  );

-- Existing message RLS, content screening, reports, account deletion, and
-- private locker-media storage policies remain authoritative.
notify pgrst, 'reload schema';
