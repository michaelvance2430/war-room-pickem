select cron.schedule(
  'war-room-bowl-lines',
  '*/15 * * 1,11,12 *',
  $cron$
  select net.http_post(
    url := 'https://dorhjepugsjpmnuzdzck.supabase.co/functions/v1/bowl-lines',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (
        select decrypted_secret from vault.decrypted_secrets
        where name = 'war_room_push_anon_key'
      )
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000
  );
  $cron$
);
