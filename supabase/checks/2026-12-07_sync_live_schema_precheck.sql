-- Read-only pre-check for supabase/migrations/20261207000000_sync_live_schema.sql.
-- Run it in the Supabase SQL editor BEFORE the migration. It changes
-- nothing: it's one SELECT, so the editor shows every row.
--
-- severity:
--   BLOCKS  the migration will stop (and change nothing) until these are fixed
--   WARN    the migration runs, but these rows need a look (see detail)
--   INFO    what's live now: old triggers, policies and functions the
--           migration will replace or remove, and objects it leaves alone
SELECT severity, item, found, detail FROM (
  -- ---------- BLOCKS ----------
  SELECT 1 AS ord, 'BLOCKS' AS severity, 'habits with target_count outside 1-10' AS item,
    (SELECT count(*) FROM public.habits WHERE target_count NOT BETWEEN 1 AND 10)::text AS found,
    (SELECT string_agg(id || ' (' || target_count || ')', ', ') FROM (
       SELECT id, target_count FROM public.habits WHERE target_count NOT BETWEEN 1 AND 10 LIMIT 20) s) AS detail
  UNION ALL
  SELECT 1, 'BLOCKS', 'habits with an unknown frequency',
    (SELECT count(*) FROM public.habits WHERE frequency IS NULL OR frequency NOT IN ('daily', 'weekly', 'custom'))::text,
    (SELECT string_agg(id || ' (' || coalesce(frequency, 'NULL') || ')', ', ') FROM (
       SELECT id, frequency FROM public.habits
       WHERE frequency IS NULL OR frequency NOT IN ('daily', 'weekly', 'custom') LIMIT 20) s)
  UNION ALL
  SELECT 1, 'BLOCKS', 'completions with mood_rating outside 1-5',
    (SELECT count(*) FROM public.completions WHERE mood_rating NOT BETWEEN 1 AND 5)::text,
    (SELECT string_agg(id::text, ', ') FROM (
       SELECT id FROM public.completions WHERE mood_rating NOT BETWEEN 1 AND 5 LIMIT 20) s)
  UNION ALL
  SELECT 1, 'BLOCKS', 'achievements with an unknown rarity',
    (SELECT count(*) FROM public.achievements
     WHERE rarity IS NULL OR rarity NOT IN ('common', 'rare', 'epic', 'legendary'))::text,
    (SELECT string_agg(key || ' (' || coalesce(rarity, 'NULL') || ')', ', ') FROM (
       SELECT key, rarity FROM public.achievements
       WHERE rarity IS NULL OR rarity NOT IN ('common', 'rare', 'epic', 'legendary') LIMIT 20) s)
  UNION ALL
  SELECT 1, 'BLOCKS', 'achievements without a key, or sharing a key',
    ((SELECT count(*) FROM public.achievements WHERE key IS NULL)
     + (SELECT count(*) FROM (SELECT key FROM public.achievements GROUP BY key HAVING count(*) > 1) d))::text,
    (SELECT string_agg(coalesce(key, 'NULL') || ' x' || n, ', ') FROM (
       SELECT key, count(*) n FROM public.achievements GROUP BY key
       HAVING count(*) > 1 OR key IS NULL LIMIT 20) s)
  UNION ALL
  SELECT 1, 'BLOCKS', 'achievements unlocked more than once by the same user',
    (SELECT count(*) FROM (SELECT 1 FROM public.user_achievements
       GROUP BY user_id, achievement_id HAVING count(*) > 1) d)::text,
    (SELECT string_agg(user_id || ' / ' || achievement_id || ' x' || n, ', ') FROM (
       SELECT user_id, achievement_id, count(*) n FROM public.user_achievements
       GROUP BY user_id, achievement_id HAVING count(*) > 1 LIMIT 20) s)

  -- ---------- WARN ----------
  UNION ALL
  SELECT 2, 'WARN', 'habits with created_at in the future',
    (SELECT count(*) FROM public.habits WHERE created_at > now())::text,
    'check_in refuses check-ins before created_at, and after the migration a trigger keeps created_at from being edited. Fix these BEFORE running the migration. Rows: '
      || coalesce((SELECT string_agg(id || ' (' || created_at || ')', ', ') FROM (
           SELECT id, created_at FROM public.habits WHERE created_at > now() LIMIT 20) s), 'none')
  UNION ALL
  SELECT 2, 'WARN', 'habits checked in before their created_at',
    (SELECT count(DISTINCT h.id) FROM public.habits h
     JOIN public.completions c ON c.habit_id = h.id WHERE c.completed_at < h.created_at)::text,
    'Not blocking: old check-ins stay. Only matters for "log yesterday" on these habits.'
  UNION ALL
  SELECT 2, 'WARN', 'user_profiles with a time zone Postgres may not know',
    (SELECT count(*) FROM public.user_profiles
     WHERE timezone IS NOT NULL
       AND timezone NOT IN (SELECT name FROM pg_timezone_names)
       AND upper(timezone) NOT IN (SELECT upper(abbrev) FROM pg_timezone_abbrevs))::text,
    'check_in fails for these users until the app saves their browser time zone (it does on the next visit). Values: '
      || coalesce((SELECT string_agg(DISTINCT timezone, ', ') FROM public.user_profiles
           WHERE timezone IS NOT NULL
             AND timezone NOT IN (SELECT name FROM pg_timezone_names)
             AND upper(timezone) NOT IN (SELECT upper(abbrev) FROM pg_timezone_abbrevs)), 'none')
  UNION ALL
  SELECT 2, 'WARN', 'users without a user_stats or user_profiles row',
    (SELECT count(*) FROM auth.users u
     WHERE NOT EXISTS (SELECT 1 FROM public.user_stats s WHERE s.user_id = u.id)
        OR NOT EXISTS (SELECT 1 FROM public.user_profiles p WHERE p.user_id = u.id))::text,
    'The migration adds the missing rows (check_in needs user_stats). Existing rows are not changed.'
  UNION ALL
  SELECT 2, 'WARN', 'public tables with row-level security OFF',
    (SELECT count(*) FROM pg_class c
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND NOT c.relrowsecurity)::text,
    'Anyone with the public anon key can read and write these: '
      || coalesce((SELECT string_agg(relname, ', ') FROM pg_class
           WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' AND NOT relrowsecurity), 'none')
  UNION ALL
  SELECT 2, 'WARN', 'view ' || c.relname || ' (not in schema.sql, left alone)',
    CASE WHEN coalesce(c.reloptions::text, '') LIKE '%security_invoker=true%'
         THEN 'security_invoker' ELSE 'runs as owner' END,
    'A view that runs as its owner ignores row-level security. Readable by anon: '
      || has_table_privilege('anon', c.oid, 'SELECT')
      || ', by authenticated: ' || has_table_privilege('authenticated', c.oid, 'SELECT')
  FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'v'

  -- ---------- INFO: live now ----------
  UNION ALL
  SELECT 3, 'INFO', 'trigger ' || t.tgname || ' on ' || c.relnamespace::regnamespace || '.' || c.relname,
    p.proname || '()',
    CASE
      WHEN (c.relname::text, t.tgname::text) IN (('habits', 'update_habits_updated_at'),
            ('habits', 'habits_server_created_at'), ('user_profiles', 'update_user_profiles_updated_at'),
            ('user_profiles', 'user_profiles_valid_timezone'), ('users', 'on_auth_user_created'))
        THEN 'in schema.sql: recreated'
      WHEN pn.nspname = 'public' AND (c.relname = 'users' OR c.relname IN ('user_profiles', 'user_stats',
            'habits', 'completions', 'categories', 'achievements', 'user_achievements'))
        THEN 'not in schema.sql: DROPPED by the migration'
      ELSE 'left alone'
    END
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_proc p ON p.oid = t.tgfoid
  JOIN pg_namespace pn ON pn.oid = p.pronamespace
  WHERE NOT t.tgisinternal
    AND (c.relnamespace = 'public'::regnamespace OR c.oid = 'auth.users'::regclass)
  UNION ALL
  SELECT 3, 'INFO', 'policy "' || policyname || '" on ' || tablename,
    cmd,
    CASE WHEN tablename IN ('user_profiles', 'user_stats', 'habits', 'completions', 'categories',
                            'achievements', 'user_achievements')
         THEN 'replaced by schema.sql''s policies' ELSE 'left alone' END
      || ' | USING ' || coalesce(qual, '-') || ' | WITH CHECK ' || coalesce(with_check, '-')
  FROM pg_policies WHERE schemaname = 'public'
  UNION ALL
  SELECT 3, 'INFO', 'function ' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
    CASE WHEN p.prosecdef THEN 'security definer' ELSE 'invoker' END,
    CASE WHEN p.proname IN ('increment_user_points', 'update_user_stats_on_completion',
                            'update_stats_on_habit_create', 'update_stats_on_habit_archive',
                            'create_user_profile')
         THEN 'not in schema.sql: DROPPED by the migration'
         WHEN p.proname IN ('update_updated_at_column', 'keep_server_created_at', 'validate_timezone',
                            'handle_new_user', 'user_time_zone', 'habit_current_streak',
                            'achievement_value', 'unlock_achievement', 'check_in',
                            'undo_check_in', 'delete_my_account')
         THEN 'in schema.sql: replaced'
         ELSE 'not in schema.sql: left alone' END
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
  UNION ALL
  SELECT 3, 'INFO', 'constraint ' || conname || ' on ' || conrelid::regclass,
    contype::text, pg_get_constraintdef(oid)
  FROM pg_constraint
  WHERE conrelid IN ('public.habits'::regclass, 'public.completions'::regclass,
                     'public.achievements'::regclass, 'public.user_achievements'::regclass)
    AND contype IN ('c', 'u')
) checks
ORDER BY ord, item;
