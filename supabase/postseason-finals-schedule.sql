-- Reuse the project's authenticated Edge request and its Vault reference.
do $$
declare invoke text;
begin
  select replace(command,'/functions/v1/bowl-lines','/functions/v1/cfb-postseason-finals')
    into strict invoke from cron.job where jobname='war-room-bowl-lines';
  if strpos(invoke,'/functions/v1/cfb-postseason-finals')=0 then
    raise exception 'Missing postseason function URL';
  end if;
  perform cron.schedule('war-room-postseason-finals','*/15 * * 1,12 *',invoke);
end;$$;
