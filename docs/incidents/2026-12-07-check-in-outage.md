# Incident: check-ins failing on production

| | |
|---|---|
| **Date reported** | 2026-12-07 |
| **Date resolved** | 2026-12-10 |
| **Severity** | High: the app's core feature was unavailable for every user |
| **Status** | Resolved |
| **Fix** | `supabase/migrations/20261207000000_sync_live_schema.sql`, `supabase/migrations/20261210000000_drop_unused_db_objects.sql` |

## Summary

Every check-in on https://habitflow-hs.vercel.app failed with:

> Failed to update habit: Could not find the function public.check_in(p_habit_id) in the schema cache

Creating habits still worked. The cause was that the live Supabase database was behind `src/supabase/schema.sql`: the server-side functions the app calls had been written and tested in the repo, but never applied to the production database.

While fixing it, three security problems in the live database were found and closed.

## Impact

- **Check-ins:** failed for all users. This is the app's main action.
- **Also broken, for the same reason:** undo, unlocking achievements, and in-app account deletion. Their database functions didn't exist either.
- **Data:** no data was lost or corrupted. Existing habits, check-ins and points were unchanged.
- **Start time:** unknown. The outage began when frontend code calling `check_in` was deployed, which happened before it was noticed.

## Timeline

- **2026-12-07:** while testing the signup flow with a new account, a check-in failed with the error above.
- **2026-12-07:** a read-only query on the live database (`pg_proc`) returned no rows for `check_in`, `undo_check_in`, `unlock_achievement` or `delete_my_account`. Diagnosis confirmed: the functions were missing, not broken.
- **2026-12-07:** a full read-only snapshot of the live schema (functions, triggers, policies, columns) was compared with `schema.sql`. A migration, a read-only pre-check and a read-only verification query were written and tested against a PGlite copy built to match the live database.
- **2026-12-10:** the pre-check was run on production. No blocking issues; one user was missing a `user_stats` row.
- **2026-12-10:** the migration was applied and the verification passed (38/38 checks). Check-ins, undo, the daily-target limit, "Log yesterday" and signup were tested on the live site.
- **2026-12-10:** a second migration removed unused objects that exposed data. Supabase Security Advisor confirmed the warnings were gone.

## Root cause

Database changes lived in a single `schema.sql` file with no record of what had been applied to production. Several features moved logic into the database (check-ins with row locking, server-verified achievements, account deletion), and the frontend was deployed to call those functions. Applying `schema.sql` to the live database was a manual step, it wasn't done, and nothing flagged the difference.

Tests didn't catch it because they ran against a fresh PGlite database built from `schema.sql`. That database was correct; production was not.

## What else the investigation found

Comparing production with `schema.sql` showed problems beyond the missing functions:

1. **Points could be added by any client.** An old function, `increment_user_points(p_user_id, p_points)`, was still callable and let a client add any number of points. It was dropped.
2. **Points would have been doubled.** An old trigger on `completions` added 10 points on every insert. Once `check_in` existed (which also adds 10), every check-in would have given 20 points. The trigger and its function were dropped.
3. **Direct writes were allowed.** Old row-level security policies let users insert and update their own completions and stats directly, bypassing the server rules. They were replaced with `schema.sql`'s policies, which make completions, points and achievement unlocks read-only to clients.
4. **Two views exposed every user's data.** `habits_with_stats` and `user_dashboard_stats` ran with their owner's permissions, which bypasses row-level security, and were readable with the public anon key. They were unused by the app and were dropped.
5. **A table had row-level security turned off.** `habit_reminders` was unused and empty, and was dropped.
6. **One user had no `user_stats` row,** which `check_in` needs. The migration added it.

## How it was fixed

The sync migration:

- runs in a single transaction, so it either applies fully or not at all;
- is safe to run more than once;
- adds only missing columns, constraints, functions and triggers, and doesn't change existing rows (apart from inserting the missing stats row);
- removes the old triggers and functions before creating the new ones, so points can't be counted twice;
- applies the stricter policies last, in the same transaction as the functions that replace direct writes, so there's no moment where writes are blocked but `check_in` doesn't exist yet;
- ends with `notify pgrst, 'reload schema'` so the API picks up the changes immediately.

It was checked in three steps: a read-only pre-check for data that would block it, the migration itself, and a read-only verification of 38 conditions.

## What changed to prevent this

- **Migrations:** every database change now gets its own timestamped file in `supabase/migrations/` (Supabase CLI format, `YYYYMMDDHHMMSS_name.sql`), instead of only editing `schema.sql`.
- **Rule in `CLAUDE.md`:** any change to `schema.sql` must come with a migration, and the change report must say that it needs to be run on the live database.
- **Read-only checks:** pre-check and verification queries live in `supabase/checks/` and can be reused for future migrations.

## Follow-ups

- [ ] Add a post-deploy check: a read-only query (or test) confirming every function the frontend calls with `supabase.rpc()` exists in production.
- [ ] Consider applying migrations with `supabase db push` instead of pasting them into the SQL editor.
- [ ] Drop the unused, now-stale columns in `user_stats` (`total_completions`, `current_points`, `current_level`, `habits_created`, `habits_archived`) in a later migration.
- [ ] Compare the live achievement keys with `seed.sql` before running it on production, to avoid duplicates.

## Lessons

- Passing tests prove the code is right, not that production matches it. The gap was between the repo and the live database, which no test covered.
- When the database and the code can drift apart, the deploy process needs a step that applies database changes, not a person's memory.
- Comparing production with the source of truth found security problems that weren't part of the original bug. It was worth doing the full comparison instead of only adding the missing function.