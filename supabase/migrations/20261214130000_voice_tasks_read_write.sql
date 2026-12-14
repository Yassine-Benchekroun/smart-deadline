begin;

set local role smart_deadline_owner;

-- The Data API runs stable functions in a read-only transaction. my_tasks and
-- voice_caller check the caller with require_actor(), which locks the profile
-- row (FOR SHARE), so they failed with HTTP 405 when called from the app.
-- They must be volatile, like the app's other session-checked functions.
alter function app_private.my_tasks() volatile;
alter function api.my_tasks() volatile;
alter function app_private.voice_caller() volatile;
alter function api.voice_caller() volatile;

commit;
