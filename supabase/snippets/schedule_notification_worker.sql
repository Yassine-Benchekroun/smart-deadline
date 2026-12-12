-- Run once in the SQL editor of an owner-authorized hosted project, after
-- deploying the notification-worker function and setting its secrets.
-- Do not commit real values. Replace the two placeholders in the editor only.
--
-- Prerequisites (Dashboard → Database → Extensions): pg_cron and pg_net.
-- Function secrets (Dashboard → Edge Functions → Secrets):
--   NOTIFICATION_WORKER_SECRET  random value of at least 32 characters
--   FCM_SERVICE_ACCOUNT         Firebase service-account JSON for FCM HTTP v1
-- See https://supabase.com/docs/guides/functions/schedule-functions

select vault.create_secret('https://YOUR_PROJECT_REF.supabase.co', 'smart_deadline_project_url');
select vault.create_secret('SAME_VALUE_AS_NOTIFICATION_WORKER_SECRET', 'smart_deadline_worker_secret');

-- A UTC one-minute tick. The database computes Casablanca dates and times.
select cron.schedule(
  'smart-deadline-notification-worker',
  '* * * * *',
  $$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'smart_deadline_project_url')
      || '/functions/v1/notification-worker',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (
        select decrypted_secret from vault.decrypted_secrets where name = 'smart_deadline_worker_secret'
      )
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 55000
  );
  $$
);

-- To pause reminders: select cron.unschedule('smart-deadline-notification-worker');
