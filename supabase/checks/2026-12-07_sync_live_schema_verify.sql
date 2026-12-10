-- Read-only check for AFTER supabase/migrations/20261207000000_sync_live_schema.sql.
-- Run it in the Supabase SQL editor. Every row should have ok = true;
-- failed rows sort first.
WITH expected_policies(tablename, policyname, cmd) AS (
  VALUES
    ('user_profiles', 'Users can view own profile', 'SELECT'),
    ('user_profiles', 'Users can update own profile', 'UPDATE'),
    ('user_stats', 'Users can view own stats', 'SELECT'),
    ('habits', 'Users can view own habits', 'SELECT'),
    ('habits', 'Users can create own habits', 'INSERT'),
    ('habits', 'Users can update own habits', 'UPDATE'),
    ('habits', 'Users can delete own habits', 'DELETE'),
    ('completions', 'Users can view own completions', 'SELECT'),
    ('categories', 'Users can view own categories', 'SELECT'),
    ('categories', 'Users can create own categories', 'INSERT'),
    ('categories', 'Users can update own categories', 'UPDATE'),
    ('categories', 'Users can delete own categories', 'DELETE'),
    ('achievements', 'Authenticated users can view achievements', 'SELECT'),
    ('user_achievements', 'Users can view own achievements', 'SELECT')
),
live_policies AS (
  SELECT tablename::text, policyname::text, cmd::text FROM pg_policies
  WHERE schemaname = 'public'
    AND tablename IN ('user_profiles', 'user_stats', 'habits', 'completions',
                      'categories', 'achievements', 'user_achievements')
),
expected_triggers(relid, tgname, fn) AS (
  VALUES
    ('public.habits'::regclass, 'update_habits_updated_at', 'update_updated_at_column'),
    ('public.habits'::regclass, 'habits_server_created_at', 'keep_server_created_at'),
    ('public.user_profiles'::regclass, 'update_user_profiles_updated_at', 'update_updated_at_column'),
    ('public.user_profiles'::regclass, 'user_profiles_valid_timezone', 'validate_timezone'),
    ('auth.users'::regclass, 'on_auth_user_created', 'handle_new_user')
),
live_triggers AS (
  SELECT t.tgrelid::regclass AS relid, t.tgname::text, p.proname::text AS fn
  FROM pg_trigger t
  JOIN pg_proc p ON p.oid = t.tgfoid
  WHERE NOT t.tgisinternal
    AND p.pronamespace = 'public'::regnamespace
    AND t.tgrelid IN ('public.user_profiles'::regclass, 'public.user_stats'::regclass,
                      'public.habits'::regclass, 'public.completions'::regclass,
                      'public.categories'::regclass, 'public.achievements'::regclass,
                      'public.user_achievements'::regclass, 'auth.users'::regclass)
),
expected_functions(sig, definer) AS (
  VALUES
    ('public.check_in(uuid, timestamptz)', true),
    ('public.undo_check_in(uuid)', true),
    ('public.unlock_achievement(uuid)', true),
    ('public.delete_my_account()', true),
    ('public.handle_new_user()', true),
    ('public.achievement_value(text)', false),
    ('public.habit_current_streak(uuid, integer, text)', false),
    ('public.user_time_zone()', false),
    ('public.keep_server_created_at()', false),
    ('public.validate_timezone()', false),
    ('public.update_updated_at_column()', false)
)
SELECT ok, check_name, detail FROM (
  -- Functions exist, with the right security mode
  SELECT 'function ' || e.sig AS check_name,
    coalesce(p.prosecdef = e.definer, false) AS ok,
    CASE WHEN p.oid IS NULL THEN 'missing'
         WHEN p.prosecdef THEN 'security definer' ELSE 'invoker' END AS detail
  FROM expected_functions e
  LEFT JOIN pg_proc p ON p.oid = to_regprocedure(e.sig)

  -- Old functions are gone
  UNION ALL
  SELECT 'removed ' || sig, to_regprocedure(sig) IS NULL,
    CASE WHEN to_regprocedure(sig) IS NULL THEN 'gone' ELSE 'still there' END
  FROM (VALUES ('public.check_in(uuid)'), ('public.increment_user_points(uuid, integer)'),
               ('public.update_user_stats_on_completion()'), ('public.update_stats_on_habit_create()'),
               ('public.update_stats_on_habit_archive()'), ('public.create_user_profile()')) old(sig)

  -- Who may call what
  UNION ALL
  SELECT 'authenticated can call ' || sig,
    to_regprocedure(sig) IS NOT NULL AND has_function_privilege('authenticated', to_regprocedure(sig), 'EXECUTE'), ''
  FROM (VALUES ('public.check_in(uuid, timestamptz)'), ('public.undo_check_in(uuid)'),
               ('public.unlock_achievement(uuid)'), ('public.delete_my_account()')) f(sig)
  UNION ALL
  SELECT 'authenticated can NOT call helper ' || sig,
    to_regprocedure(sig) IS NOT NULL AND NOT has_function_privilege('authenticated', to_regprocedure(sig), 'EXECUTE'), ''
  FROM (VALUES ('public.achievement_value(text)'), ('public.habit_current_streak(uuid, integer, text)'),
               ('public.user_time_zone()')) f(sig)
  UNION ALL
  SELECT 'anon can NOT call public.delete_my_account()',
    to_regprocedure('public.delete_my_account()') IS NOT NULL
      AND NOT has_function_privilege('anon', to_regprocedure('public.delete_my_account()'), 'EXECUTE'), ''

  -- Triggers: exactly schema.sql's
  UNION ALL
  SELECT 'triggers match schema.sql',
    NOT EXISTS (SELECT relid, tgname, fn FROM expected_triggers EXCEPT SELECT relid, tgname, fn FROM live_triggers)
      AND NOT EXISTS (SELECT relid, tgname, fn FROM live_triggers EXCEPT SELECT relid, tgname, fn FROM expected_triggers),
    coalesce((SELECT string_agg('missing ' || relid || '.' || tgname, ', ')
              FROM (SELECT relid, tgname, fn FROM expected_triggers EXCEPT SELECT relid, tgname, fn FROM live_triggers) m), '')
      || coalesce((SELECT ' extra ' || string_agg(relid || '.' || tgname || ' → ' || fn, ', ')
              FROM (SELECT relid, tgname, fn FROM live_triggers EXCEPT SELECT relid, tgname, fn FROM expected_triggers) x), '')

  -- Policies: exactly schema.sql's (completions, user_stats, user_achievements read-only)
  UNION ALL
  SELECT 'policies match schema.sql',
    NOT EXISTS (SELECT * FROM expected_policies EXCEPT SELECT * FROM live_policies)
      AND NOT EXISTS (SELECT * FROM live_policies EXCEPT SELECT * FROM expected_policies),
    coalesce((SELECT string_agg('missing "' || policyname || '" on ' || tablename, ', ')
              FROM (SELECT * FROM expected_policies EXCEPT SELECT * FROM live_policies) m), '')
      || coalesce((SELECT ' extra ' || string_agg('"' || policyname || '" ' || cmd || ' on ' || tablename, ', ')
              FROM (SELECT * FROM live_policies EXCEPT SELECT * FROM expected_policies) x), '')

  -- Row-level security on
  UNION ALL
  SELECT 'row-level security on ' || relname, relrowsecurity, ''
  FROM pg_class
  WHERE relnamespace = 'public'::regnamespace
    AND relname IN ('user_profiles', 'user_stats', 'habits', 'completions',
                    'categories', 'achievements', 'user_achievements')

  -- Constraints the functions and seed.sql rely on
  UNION ALL
  SELECT 'unique (user_id, achievement_id) on user_achievements',
    EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = 'public.user_achievements'::regclass
      AND i.indisunique AND i.indpred IS NULL
      AND (SELECT array_agg(a.attname::text ORDER BY a.attname::text) FROM pg_attribute a
           WHERE a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)) = ARRAY['achievement_id', 'user_id']), ''
  UNION ALL
  SELECT 'unique (key) on achievements',
    EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = 'public.achievements'::regclass
      AND i.indisunique AND i.indpred IS NULL
      AND (SELECT array_agg(a.attname::text ORDER BY a.attname::text) FROM pg_attribute a
           WHERE a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)) = ARRAY['key']), ''
  UNION ALL
  SELECT 'habits_target_count_range (1-10)',
    EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.habits'::regclass
            AND conname = 'habits_target_count_range'), ''

  -- Every user can check in (check_in needs a user_stats row)
  UNION ALL
  SELECT 'every user has user_stats and user_profiles rows',
    NOT EXISTS (SELECT 1 FROM auth.users u
      WHERE NOT EXISTS (SELECT 1 FROM public.user_stats s WHERE s.user_id = u.id)
         OR NOT EXISTS (SELECT 1 FROM public.user_profiles p WHERE p.user_id = u.id)),
    (SELECT count(*) FROM auth.users)::text || ' users'
) results
ORDER BY ok, check_name;
