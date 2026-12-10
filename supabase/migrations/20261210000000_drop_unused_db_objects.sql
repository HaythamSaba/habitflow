-- ============================================================
-- Drop unused database objects flagged by the 2026-12-07 schema sync
-- (2026-12-10)
-- ============================================================
-- Why: the live database has three objects schema.sql doesn't know
-- about, none used by the app or by any migration:
-- - public.habits_with_stats and public.user_dashboard_stats are views.
--   If either runs as its owner (SECURITY DEFINER view) instead of as
--   the querying user (SECURITY INVOKER), it skips row-level security,
--   so anyone with the anon/authenticated API key could read every
--   user's data through it. Supabase's Security Advisor flags this.
-- - public.habit_reminders is a table with row-level security off, so
--   anyone with the anon key can read and write it. Confirmed empty of
--   data worth keeping before writing this migration.
--
-- Confirmed before writing this: nothing in src/, schema.sql or any
-- other migration references habits_with_stats, user_dashboard_stats
-- or habit_reminders.
--
-- Safety:
-- - One transaction: applies fully or not at all.
-- - Safe to run twice: everything is IF EXISTS.
-- - Drops only these three objects. No other table, view, row or
--   column is touched.

BEGIN;

SET LOCAL lock_timeout = '10s';

DROP VIEW IF EXISTS public.habits_with_stats;
DROP VIEW IF EXISTS public.user_dashboard_stats;
DROP TABLE IF EXISTS public.habit_reminders;

COMMIT;

-- Make the API (PostgREST) stop exposing the dropped objects right away
NOTIFY pgrst, 'reload schema';
