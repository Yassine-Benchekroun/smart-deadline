-- Security advisor 0014: keep pg_net out of the public schema.
-- pg_net cannot be moved with ALTER EXTENSION ... SET SCHEMA, so recreate it.
-- Its functions stay in the "net" schema, so the Cron job keeps working.
drop extension if exists pg_net;
create extension if not exists pg_net with schema extensions;
