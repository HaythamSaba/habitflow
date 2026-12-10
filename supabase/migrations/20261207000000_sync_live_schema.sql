-- ============================================================
-- Sync the live database with src/supabase/schema.sql (2026-12-07)
-- ============================================================
-- Why: the live database never got the server-side work from audits
-- R1, R17, R19 and R20 (check_in, undo_check_in, unlock_achievement,
-- delete_my_account, their helpers, triggers and stricter policies), so
-- every check-in fails with "Could not find the function
-- public.check_in(p_habit_id) in the schema cache".
--
-- How to run: Supabase dashboard → SQL editor → paste this whole file →
-- Run. Run the read-only pre-check (supabase/checks/
-- 2026-12-07_sync_live_schema_precheck.sql) first and the verification
-- (…_verify.sql) after. (Those check files keep their original
-- date-stamped names; only migration files use the CLI timestamp format.)
--
-- Safety:
-- - One transaction: it applies fully or not at all.
-- - Safe to run twice: everything is IF NOT EXISTS, CREATE OR REPLACE,
--   or dropped and recreated.
-- - No DROP TABLE, TRUNCATE, DELETE or UPDATE. The only rows written are
--   missing user_profiles / user_stats rows for existing users (check_in
--   and unlock_achievement fail without a user_stats row); existing rows
--   are never changed.
-- - Function bodies, grants and revokes are copied verbatim from
--   schema.sql.
-- - Order: functions and grants first, the stricter policies (completions,
--   user_stats and user_achievements read-only) last. Inside one
--   transaction they go live together at COMMIT, so there's no moment
--   where direct writes are blocked but check_in doesn't exist yet.
-- - Old triggers, policies and trigger functions that schema.sql doesn't
--   have are removed, so the end state matches schema.sql. Only objects in
--   the public schema are touched (Supabase's own and webhook triggers
--   stay). Tables and views that schema.sql doesn't know
--   (habit_reminders, habits_with_stats, user_dashboard_stats) and extra
--   columns are left alone.

BEGIN;

-- Fail fast instead of waiting behind live traffic for a table lock
SET LOCAL lock_timeout = '10s';

-- ------------------------------------------------------------
-- 1. Data guards: stop with a clear message if existing rows would
--    break a constraint added below (the pre-check shows the rows).
--    Problems that don't block the migration are only reported.
-- ------------------------------------------------------------
DO $$
DECLARE
  problems TEXT[] := '{}';
  n INTEGER;
  tz RECORD;
BEGIN
  SELECT COUNT(*) INTO n FROM public.habits
  WHERE target_count IS NOT NULL AND target_count NOT BETWEEN 1 AND 10;
  IF n > 0 THEN problems := problems || format('%s habits with target_count outside 1-10', n); END IF;

  SELECT COUNT(*) INTO n FROM public.habits
  WHERE frequency IS NULL OR frequency NOT IN ('daily', 'weekly', 'custom');
  IF n > 0 THEN problems := problems || format('%s habits with an unknown frequency', n); END IF;

  SELECT COUNT(*) INTO n FROM public.completions
  WHERE mood_rating IS NOT NULL AND mood_rating NOT BETWEEN 1 AND 5;
  IF n > 0 THEN problems := problems || format('%s completions with mood_rating outside 1-5', n); END IF;

  SELECT COUNT(*) INTO n FROM public.achievements
  WHERE rarity IS NULL OR rarity NOT IN ('common', 'rare', 'epic', 'legendary');
  IF n > 0 THEN problems := problems || format('%s achievements with an unknown rarity', n); END IF;

  SELECT COUNT(*) INTO n FROM public.achievements WHERE key IS NULL;
  IF n > 0 THEN problems := problems || format('%s achievements without a key', n); END IF;

  SELECT COUNT(*) INTO n FROM (
    SELECT key FROM public.achievements GROUP BY key HAVING COUNT(*) > 1
  ) dup;
  IF n > 0 THEN problems := problems || format('%s achievement keys used more than once', n); END IF;

  SELECT COUNT(*) INTO n FROM (
    SELECT 1 FROM public.user_achievements
    GROUP BY user_id, achievement_id HAVING COUNT(*) > 1
  ) dup;
  IF n > 0 THEN problems := problems || format('%s achievements unlocked twice by the same user', n); END IF;

  IF array_length(problems, 1) > 0 THEN
    RAISE EXCEPTION 'Migration stopped, nothing was changed: %. Run the pre-check to see the rows.',
      array_to_string(problems, '; ');
  END IF;

  -- Not blocking: reported so they can be looked at
  SELECT COUNT(*) INTO n FROM public.habits WHERE created_at > NOW();
  IF n > 0 THEN
    RAISE NOTICE '% habits have created_at in the future; check_in refuses check-ins before it, and the new trigger stops it being edited afterwards', n;
  END IF;

  FOR tz IN SELECT DISTINCT timezone FROM public.user_profiles WHERE timezone IS NOT NULL LOOP
    BEGIN
      PERFORM NOW() AT TIME ZONE tz.timezone;
    EXCEPTION WHEN OTHERS THEN
      RAISE NOTICE 'Unknown time zone % in user_profiles: check-ins fail for those users until the app saves their browser time zone', tz.timezone;
    END;
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 2. Columns: add any that are missing (none were in the 2026-12-07
--    snapshot). Defaults fill existing rows; NOT NULL columns without a
--    default can't be added to filled tables and exist live already.
-- ------------------------------------------------------------
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS display_name TEXT;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS avatar_url TEXT;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS timezone TEXT DEFAULT 'UTC';
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS theme TEXT DEFAULT 'light';
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS notification_enabled BOOLEAN DEFAULT false;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS notification_time TIME;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS week_start_day INTEGER DEFAULT 0;
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS total_completions INTEGER DEFAULT 0;
ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS total_points INTEGER DEFAULT 0;
ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS level INTEGER DEFAULT 1;
ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS longest_streak INTEGER DEFAULT 0;
ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS current_streak INTEGER DEFAULT 0;
ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS habits_created INTEGER DEFAULT 0;
ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS habits_archived INTEGER DEFAULT 0;
ALTER TABLE public.user_stats ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS description TEXT;
ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS frequency_days INTEGER[];
ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS target_count INTEGER DEFAULT 1;
ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS archived BOOLEAN DEFAULT false;
ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS position INTEGER DEFAULT 0;
ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.habits ADD COLUMN IF NOT EXISTS category_id UUID
  REFERENCES public.categories(id) ON DELETE SET NULL;

ALTER TABLE public.completions ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.completions ADD COLUMN IF NOT EXISTS notes TEXT;
ALTER TABLE public.completions ADD COLUMN IF NOT EXISTS mood_rating INTEGER;
ALTER TABLE public.completions ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

ALTER TABLE public.categories ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

ALTER TABLE public.achievements ADD COLUMN IF NOT EXISTS points_reward INTEGER DEFAULT 0;
ALTER TABLE public.achievements ADD COLUMN IF NOT EXISTS sort_order INTEGER DEFAULT 0;

ALTER TABLE public.user_achievements ADD COLUMN IF NOT EXISTS unlocked_at TIMESTAMPTZ DEFAULT NOW();
ALTER TABLE public.user_achievements ADD COLUMN IF NOT EXISTS progress INTEGER DEFAULT 0;

-- Same defaults as schema.sql on columns that already existed (changes
-- no rows, only what new rows get)
ALTER TABLE public.user_profiles
  ALTER COLUMN timezone SET DEFAULT 'UTC',
  ALTER COLUMN theme SET DEFAULT 'light',
  ALTER COLUMN notification_enabled SET DEFAULT false,
  ALTER COLUMN week_start_day SET DEFAULT 0,
  ALTER COLUMN created_at SET DEFAULT NOW(),
  ALTER COLUMN updated_at SET DEFAULT NOW();

ALTER TABLE public.user_stats
  ALTER COLUMN total_completions SET DEFAULT 0,
  ALTER COLUMN total_points SET DEFAULT 0,
  ALTER COLUMN level SET DEFAULT 1,
  ALTER COLUMN longest_streak SET DEFAULT 0,
  ALTER COLUMN current_streak SET DEFAULT 0,
  ALTER COLUMN habits_created SET DEFAULT 0,
  ALTER COLUMN habits_archived SET DEFAULT 0,
  ALTER COLUMN updated_at SET DEFAULT NOW();

ALTER TABLE public.habits
  ALTER COLUMN target_count SET DEFAULT 1,
  ALTER COLUMN archived SET DEFAULT false,
  ALTER COLUMN position SET DEFAULT 0,
  ALTER COLUMN created_at SET DEFAULT NOW(),
  ALTER COLUMN updated_at SET DEFAULT NOW();

ALTER TABLE public.completions
  ALTER COLUMN completed_at SET DEFAULT NOW(),
  ALTER COLUMN created_at SET DEFAULT NOW();

ALTER TABLE public.categories ALTER COLUMN created_at SET DEFAULT NOW();

ALTER TABLE public.achievements
  ALTER COLUMN points_reward SET DEFAULT 0,
  ALTER COLUMN sort_order SET DEFAULT 0;

ALTER TABLE public.user_achievements
  ALTER COLUMN unlocked_at SET DEFAULT NOW(),
  ALTER COLUMN progress SET DEFAULT 0;

-- ------------------------------------------------------------
-- 3. Constraints from schema.sql, added only if missing. The unique ones
--    matter most: unlock_achievement relies on
--    UNIQUE (user_id, achievement_id), and seed.sql on UNIQUE (key).
-- ------------------------------------------------------------
ALTER TABLE public.achievements ALTER COLUMN key SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.habits'::regclass AND conname = 'habits_target_count_range'
  ) THEN
    ALTER TABLE public.habits ADD CONSTRAINT habits_target_count_range
      CHECK (target_count BETWEEN 1 AND 10);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.habits'::regclass AND conname = 'habits_frequency_check'
  ) THEN
    ALTER TABLE public.habits ADD CONSTRAINT habits_frequency_check
      CHECK (frequency IN ('daily', 'weekly', 'custom'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.completions'::regclass AND conname = 'completions_mood_rating_check'
  ) THEN
    ALTER TABLE public.completions ADD CONSTRAINT completions_mood_rating_check
      CHECK (mood_rating BETWEEN 1 AND 5);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.achievements'::regclass AND conname = 'achievements_rarity_check'
  ) THEN
    ALTER TABLE public.achievements ADD CONSTRAINT achievements_rarity_check
      CHECK (rarity IN ('common', 'rare', 'epic', 'legendary'));
  END IF;

  -- Any full (non-partial) unique index on exactly these columns will do,
  -- whatever it's called: that's what ON CONFLICT needs
  IF NOT EXISTS (
    SELECT 1 FROM pg_index i
    WHERE i.indrelid = 'public.achievements'::regclass
      AND i.indisunique AND i.indpred IS NULL
      AND (SELECT array_agg(a.attname::text ORDER BY a.attname::text)
           FROM pg_attribute a
           WHERE a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey)) = ARRAY['key']
  ) THEN
    ALTER TABLE public.achievements ADD CONSTRAINT achievements_key_key UNIQUE (key);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_index i
    WHERE i.indrelid = 'public.user_achievements'::regclass
      AND i.indisunique AND i.indpred IS NULL
      AND (SELECT array_agg(a.attname::text ORDER BY a.attname::text)
           FROM pg_attribute a
           WHERE a.attrelid = i.indrelid AND a.attnum = ANY (i.indkey))
          = ARRAY['achievement_id', 'user_id']
  ) THEN
    ALTER TABLE public.user_achievements
      ADD CONSTRAINT user_achievements_user_id_achievement_id_key
      UNIQUE (user_id, achievement_id);
  END IF;
END $$;

-- ------------------------------------------------------------
-- 4. Indexes and row-level security
-- ------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_habits_user_id ON public.habits(user_id);
CREATE INDEX IF NOT EXISTS idx_completions_habit_id ON public.completions(habit_id);
CREATE INDEX IF NOT EXISTS idx_completions_user_id ON public.completions(user_id);
CREATE INDEX IF NOT EXISTS idx_completions_completed_at ON public.completions(completed_at);
CREATE INDEX IF NOT EXISTS idx_categories_user_id ON public.categories(user_id);
CREATE INDEX IF NOT EXISTS idx_user_achievements_user_id ON public.user_achievements(user_id);
CREATE INDEX IF NOT EXISTS idx_user_achievements_achievement_id ON public.user_achievements(achievement_id);

ALTER TABLE public.user_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_stats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.habits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.completions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_achievements ENABLE ROW LEVEL SECURITY;

-- ------------------------------------------------------------
-- 5. Remove old triggers that schema.sql doesn't have. Live has trigger
--    functions update_user_stats_on_completion, update_stats_on_habit_create,
--    update_stats_on_habit_archive and create_user_profile. A points
--    trigger on completions would add points a second time on top of
--    check_in, and a second "create profile" trigger on auth.users would
--    make every signup fail on a duplicate key once handle_new_user
--    creates both rows. Only triggers that call a function in the public
--    schema are dropped, so Supabase's own and webhook triggers stay.
-- ------------------------------------------------------------
DO $$
DECLARE
  t RECORD;
BEGIN
  FOR t IN
    SELECT tg.tgname, c.relname
    FROM pg_trigger tg
    JOIN pg_class c ON c.oid = tg.tgrelid
    JOIN pg_namespace cn ON cn.oid = c.relnamespace
    JOIN pg_proc p ON p.oid = tg.tgfoid
    JOIN pg_namespace pn ON pn.oid = p.pronamespace
    WHERE NOT tg.tgisinternal
      AND cn.nspname = 'public'
      AND pn.nspname = 'public'
      AND c.relname IN ('user_profiles', 'user_stats', 'habits', 'completions',
                        'categories', 'achievements', 'user_achievements')
      AND (c.relname::text, tg.tgname::text) NOT IN (
        ('habits', 'update_habits_updated_at'),
        ('habits', 'habits_server_created_at'),
        ('user_profiles', 'update_user_profiles_updated_at'),
        ('user_profiles', 'user_profiles_valid_timezone')
      )
  LOOP
    EXECUTE format('DROP TRIGGER %I ON public.%I', t.tgname, t.relname);
    RAISE NOTICE 'Dropped old trigger % on %', t.tgname, t.relname;
  END LOOP;

  FOR t IN
    SELECT tg.tgname
    FROM pg_trigger tg
    JOIN pg_proc p ON p.oid = tg.tgfoid
    JOIN pg_namespace pn ON pn.oid = p.pronamespace
    WHERE tg.tgrelid = 'auth.users'::regclass
      AND NOT tg.tgisinternal
      AND pn.nspname = 'public'
      AND tg.tgname <> 'on_auth_user_created'
  LOOP
    EXECUTE format('DROP TRIGGER %I ON auth.users', t.tgname);
    RAISE NOTICE 'Dropped old trigger % on auth.users', t.tgname;
  END LOOP;
END $$;

-- The old trigger functions, once nothing uses them (a function some other
-- trigger still calls is kept rather than failing the migration)
DO $$
DECLARE
  fn TEXT;
  fn_oid REGPROCEDURE;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.update_user_stats_on_completion()',
    'public.update_stats_on_habit_create()',
    'public.update_stats_on_habit_archive()',
    'public.create_user_profile()'
  ] LOOP
    fn_oid := to_regprocedure(fn);
    IF fn_oid IS NULL THEN
      CONTINUE;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgfoid = fn_oid) THEN
      RAISE NOTICE 'Kept % : a trigger outside the HabitFlow tables still uses it', fn;
    ELSE
      EXECUTE format('DROP FUNCTION %s', fn_oid);
    END IF;
  END LOOP;
END $$;

-- ------------------------------------------------------------
-- 6. Functions, grants and revokes: copied verbatim from schema.sql
-- ------------------------------------------------------------

-- Auto-update updated_at timestamp
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
-- A habit's created_at is set by the server and never changes: check_in
-- refuses check-ins from before it, so a client mustn't be able to backdate it.
CREATE OR REPLACE FUNCTION public.keep_server_created_at()
RETURNS TRIGGER AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.created_at := NOW();
  ELSE
    NEW.created_at := OLD.created_at;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
-- check_in uses the profile's time zone to find the user's local day, so
-- reject names Postgres doesn't know instead of failing every check-in later.
CREATE OR REPLACE FUNCTION public.validate_timezone()
RETURNS TRIGGER AS $$
BEGIN
  IF NEW.timezone IS NOT NULL THEN
    PERFORM NOW() AT TIME ZONE NEW.timezone;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
-- Auto-create user profile and stats on signup
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER AS $$
BEGIN
  INSERT INTO public.user_profiles (user_id, display_name)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'display_name', split_part(NEW.email, '@', 1))
  );

  INSERT INTO public.user_stats (user_id)
  VALUES (NEW.id);

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- RPC FUNCTIONS
-- ============================================

-- ============================================
-- ACHIEVEMENT CONDITIONS
-- ============================================

-- Server copy of the unlock rules in src/lib/achievements.ts and the streak
-- rules in src/lib/streaks.ts, so unlock_achievement can refuse an
-- achievement that wasn't earned. Keep both sides in sync: 8 AM, 10 PM,
-- 5 habits for a perfect day, 5 minutes for speed and the 2026-11-17 freeze
-- start mirror constants in those files; schema.test.ts fails if the two
-- sides disagree. Days are the user's local days
-- (user_profiles.timezone). These helpers read the signed-in user's data
-- (auth.uid()) and only unlock_achievement may call them (see REVOKE below).

CREATE OR REPLACE FUNCTION public.user_time_zone()
RETURNS TEXT
LANGUAGE sql
STABLE
SET search_path = public
AS $$
  SELECT COALESCE(
    (SELECT timezone FROM user_profiles WHERE user_id = auth.uid()),
    'UTC'
  );
$$;

-- Current streak of one habit, as getHabitStreaks().current: consecutive
-- local days with the daily target met, ending today (or yesterday while
-- today is still open). The earliest single missed day in each Mon–Sun week
-- that sits between two completed days (or right before today) is frozen:
-- it keeps the streak going but doesn't add to it.
CREATE OR REPLACE FUNCTION public.habit_current_streak(
  p_habit_id UUID,
  p_target INTEGER,
  p_tz TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $$
DECLARE
  freeze_start CONSTANT DATE := DATE '2026-11-17';
  today_local DATE := (NOW() AT TIME ZONE p_tz)::date;
  done_days DATE[];
  frozen_days DATE[];
  cursor_day DATE;
  streak INTEGER := 0;
BEGIN
  SELECT COALESCE(array_agg(day_key), '{}') INTO done_days
  FROM (
    SELECT (completed_at AT TIME ZONE p_tz)::date AS day_key
    FROM completions
    WHERE habit_id = p_habit_id
    GROUP BY 1
    HAVING COUNT(*) >= GREATEST(COALESCE(p_target, 1), 1)
  ) met;

  SELECT COALESCE(array_agg(missed), '{}') INTO frozen_days
  FROM (
    SELECT DISTINCT ON (date_trunc('week', missed)) missed
    FROM (SELECT done_day + 1 AS missed FROM unnest(done_days) AS done_day) gaps
    WHERE NOT (missed = ANY (done_days))
      AND missed >= freeze_start
      AND missed < today_local
      AND (missed + 1 = today_local OR (missed + 1) = ANY (done_days))
    ORDER BY date_trunc('week', missed), missed
  ) bridged;

  cursor_day := CASE
    WHEN today_local = ANY (done_days) THEN today_local
    ELSE today_local - 1
  END;

  WHILE cursor_day = ANY (done_days) OR cursor_day = ANY (frozen_days) LOOP
    IF cursor_day = ANY (done_days) THEN
      streak := streak + 1;
    END IF;
    cursor_day := cursor_day - 1;
  END LOOP;

  RETURN streak;
END;
$$;

-- The value an achievement's condition_value is compared with, as
-- checkAchievementCondition computes it. Like the app, archived habits are
-- left out of streaks, habit counts, perfect days and the speed check;
-- totals and early/late check-ins include them. Unknown types count as 0.
CREATE OR REPLACE FUNCTION public.achievement_value(p_condition_type TEXT)
RETURNS INTEGER
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $$
DECLARE
  uid UUID := auth.uid();
  tz TEXT := public.user_time_zone();
  active_habits INTEGER;
  result INTEGER := 0;
BEGIN
  CASE p_condition_type
    WHEN 'total_completions' THEN
      SELECT COUNT(*) INTO result FROM completions WHERE user_id = uid;

    WHEN 'total_points' THEN
      SELECT total_points INTO result FROM user_stats WHERE user_id = uid;

    WHEN 'total_habits' THEN
      SELECT COUNT(*) INTO result
      FROM habits WHERE user_id = uid AND archived IS NOT TRUE;

    WHEN 'current_streak' THEN
      SELECT MAX(public.habit_current_streak(id, target_count, tz)) INTO result
      FROM habits WHERE user_id = uid AND archived IS NOT TRUE;

    WHEN 'early_completion' THEN
      SELECT COUNT(*) INTO result FROM (
        SELECT 1 FROM completions
        WHERE user_id = uid
          AND EXTRACT(HOUR FROM completed_at AT TIME ZONE tz) < 8
        LIMIT 1
      ) early;

    WHEN 'late_completion' THEN
      SELECT COUNT(*) INTO result FROM (
        SELECT 1 FROM completions
        WHERE user_id = uid
          AND EXTRACT(HOUR FROM completed_at AT TIME ZONE tz) >= 22
        LIMIT 1
      ) late;

    WHEN 'perfect_day' THEN
      -- Every active habit checked in at least once on one local day,
      -- with at least 5 active habits
      SELECT COUNT(*) INTO active_habits
      FROM habits WHERE user_id = uid AND archived IS NOT TRUE;

      IF active_habits >= 5 THEN
        SELECT COUNT(*) INTO result FROM (
          SELECT 1
          FROM completions c
          JOIN habits h ON h.id = c.habit_id
          WHERE c.user_id = uid AND h.archived IS NOT TRUE
          GROUP BY (c.completed_at AT TIME ZONE tz)::date
          HAVING COUNT(DISTINCT c.habit_id) >= active_habits
          LIMIT 1
        ) perfect;
      END IF;

    WHEN 'speed_completion' THEN
      -- An active habit first checked in within 5 minutes of its creation
      SELECT COUNT(*) INTO result FROM (
        SELECT 1
        FROM habits h
        JOIN completions c ON c.habit_id = h.id
        WHERE h.user_id = uid AND h.archived IS NOT TRUE
        GROUP BY h.id, h.created_at
        HAVING MIN(c.completed_at) - h.created_at <= INTERVAL '5 minutes'
        LIMIT 1
      ) speedy;

    ELSE
      result := 0;
  END CASE;

  RETURN COALESCE(result, 0);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.user_time_zone() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.habit_current_streak(UUID, INTEGER, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.achievement_value(TEXT) FROM PUBLIC, anon, authenticated;

-- Unlock one achievement and add its bonus points, in one transaction.
-- The points come from the achievements table, never from the client, and
-- UNIQUE (user_id, achievement_id) means each achievement pays out once.
-- SECURITY DEFINER because users can't write user_achievements or
-- user_stats themselves; everything is scoped to auth.uid().
-- The condition is checked here from saved data (achievement_value), so
-- an achievement that wasn't earned is refused even if a client asks.
-- Returns true if this call unlocked it, false if it was already unlocked.
-- Replaces increment_user_points, which let a client add any amount.
DROP FUNCTION IF EXISTS public.increment_user_points(UUID, INTEGER);

CREATE OR REPLACE FUNCTION public.unlock_achievement(p_achievement_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  reward INTEGER;
  required_type TEXT;
  required_value INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT points_reward, condition_type, condition_value
  INTO reward, required_type, required_value
  FROM achievements WHERE id = p_achievement_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Achievement not found';
  END IF;

  IF EXISTS (
    SELECT 1 FROM user_achievements
    WHERE user_id = auth.uid() AND achievement_id = p_achievement_id
  ) THEN
    RETURN FALSE;
  END IF;

  IF public.achievement_value(required_type) < required_value THEN
    RAISE EXCEPTION 'Achievement not earned yet';
  END IF;

  INSERT INTO user_achievements (user_id, achievement_id, unlocked_at, progress)
  VALUES (auth.uid(), p_achievement_id, NOW(), 100)
  ON CONFLICT (user_id, achievement_id) DO NOTHING;

  IF NOT FOUND THEN
    RETURN FALSE;
  END IF;

  IF COALESCE(reward, 0) > 0 THEN
    UPDATE user_stats
    SET total_points = total_points + reward,
        updated_at = NOW()
    WHERE user_id = auth.uid();

    IF NOT FOUND THEN
      -- Rolls back the unlock above too
      RAISE EXCEPTION 'No stats row for this user';
    END IF;
  END IF;

  RETURN TRUE;
END;
$$;

GRANT EXECUTE ON FUNCTION public.unlock_achievement(UUID) TO authenticated;

-- Check in / undo a check-in, atomically with the points change.
-- The completion row and the points update happen in one transaction, so a
-- check-in can never be saved without its points (or the other way round).
-- SECURITY DEFINER because users can't update user_stats themselves; every
-- query is scoped to auth.uid(), and the 10 points are fixed here, not
-- chosen by the client.
-- Keep 10 in sync with POINTS_PER_COMPLETION in src/lib/points.ts.
--
-- p_completed_at lets a missed day be logged afterwards (audit R1). The
-- client sends local noon of yesterday; the server doesn't know the user's
-- time zone, so it only enforces a window wide enough for any zone:
-- not in the future, at most 48 hours back, and not before the habit existed.
-- The old one-argument version is dropped so the call isn't ambiguous.
--
-- A day takes at most target_count check-ins per habit, counted in the user's
-- local day (user_profiles.timezone, saved by the app). The habit row is
-- locked first, so two check-ins sent at once can't both pass that check.
DROP FUNCTION IF EXISTS public.check_in(UUID);

CREATE OR REPLACE FUNCTION public.check_in(
  p_habit_id UUID,
  p_completed_at TIMESTAMPTZ DEFAULT NOW()
)
RETURNS completions
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  new_row completions;
  habit_created_at TIMESTAMPTZ;
  habit_target INTEGER;
  user_tz TEXT;
  local_day TIMESTAMP;
  done_that_day INTEGER;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT created_at, target_count INTO habit_created_at, habit_target
  FROM habits WHERE id = p_habit_id AND user_id = auth.uid()
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Habit not found';
  END IF;

  -- One minute of slack for clock differences between client and server
  IF p_completed_at > NOW() + INTERVAL '1 minute' THEN
    RAISE EXCEPTION 'Check-in can''t be in the future';
  END IF;

  IF p_completed_at < NOW() - INTERVAL '48 hours' THEN
    RAISE EXCEPTION 'Only today and yesterday can be checked in';
  END IF;

  IF p_completed_at < habit_created_at THEN
    RAISE EXCEPTION 'Check-in is before the habit was created';
  END IF;

  SELECT timezone INTO user_tz FROM user_profiles WHERE user_id = auth.uid();
  user_tz := COALESCE(user_tz, 'UTC');

  -- Local calendar day of the check-in; its bounds are computed in local
  -- time, so days with a DST change (23 or 25 hours) are handled
  local_day := date_trunc('day', p_completed_at AT TIME ZONE user_tz);

  SELECT COUNT(*) INTO done_that_day
  FROM completions
  WHERE habit_id = p_habit_id
    AND completed_at >= local_day AT TIME ZONE user_tz
    AND completed_at < (local_day + INTERVAL '1 day') AT TIME ZONE user_tz;

  IF done_that_day >= COALESCE(habit_target, 1) THEN
    RAISE EXCEPTION 'Daily target already reached';
  END IF;

  INSERT INTO completions (habit_id, user_id, completed_at)
  VALUES (p_habit_id, auth.uid(), p_completed_at)
  RETURNING * INTO new_row;

  UPDATE user_stats
  SET total_points = total_points + 10,
      updated_at = NOW()
  WHERE user_id = auth.uid();

  IF NOT FOUND THEN
    -- Rolls back the insert above too
    RAISE EXCEPTION 'No stats row for this user';
  END IF;

  RETURN new_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.undo_check_in(p_completion_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  DELETE FROM completions
  WHERE id = p_completion_id AND user_id = auth.uid();

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Check-in not found';
  END IF;

  UPDATE user_stats
  SET total_points = total_points - 10,
      updated_at = NOW()
  WHERE user_id = auth.uid();

  IF NOT FOUND THEN
    -- Rolls back the delete above too
    RAISE EXCEPTION 'No stats row for this user';
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.check_in(UUID, TIMESTAMPTZ) TO authenticated;
GRANT EXECUTE ON FUNCTION public.undo_check_in(UUID) TO authenticated;

-- Delete the signed-in user's account (audit R17, Settings → Account).
-- Deleting the auth.users row cascades to every user table above (profile,
-- stats, habits, completions, categories, user_achievements).
-- SECURITY DEFINER because users can't delete from auth.users themselves.
-- It takes no argument and only ever deletes auth.uid(), so it can't be
-- pointed at someone else's account.
CREATE OR REPLACE FUNCTION public.delete_my_account()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  DELETE FROM auth.users WHERE id = auth.uid();
END;
$$;

REVOKE ALL ON FUNCTION public.delete_my_account() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_account() TO authenticated;

-- ------------------------------------------------------------
-- 7. Triggers from schema.sql (dropped first, so re-running is safe and
--    any old trigger with the same name now runs the right function)
-- ------------------------------------------------------------
DROP TRIGGER IF EXISTS update_habits_updated_at ON public.habits;
CREATE TRIGGER update_habits_updated_at BEFORE UPDATE ON public.habits
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS update_user_profiles_updated_at ON public.user_profiles;
CREATE TRIGGER update_user_profiles_updated_at BEFORE UPDATE ON public.user_profiles
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

DROP TRIGGER IF EXISTS habits_server_created_at ON public.habits;
CREATE TRIGGER habits_server_created_at BEFORE INSERT OR UPDATE ON public.habits
  FOR EACH ROW EXECUTE FUNCTION public.keep_server_created_at();

DROP TRIGGER IF EXISTS user_profiles_valid_timezone ON public.user_profiles;
CREATE TRIGGER user_profiles_valid_timezone
  BEFORE INSERT OR UPDATE OF timezone ON public.user_profiles
  FOR EACH ROW EXECUTE FUNCTION public.validate_timezone();

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ------------------------------------------------------------
-- 8. Missing profile / stats rows for existing users (what
--    handle_new_user creates at signup). Inserts only; existing rows are
--    left as they are.
-- ------------------------------------------------------------
INSERT INTO public.user_profiles (user_id, display_name)
SELECT u.id, COALESCE(u.raw_user_meta_data->>'display_name', split_part(u.email, '@', 1))
FROM auth.users u
ON CONFLICT (user_id) DO NOTHING;

INSERT INTO public.user_stats (user_id)
SELECT u.id FROM auth.users u
ON CONFLICT (user_id) DO NOTHING;

-- ------------------------------------------------------------
-- 9. Policies, last. Every existing policy on these tables is dropped,
--    whatever it's called, and schema.sql's set is created, so old
--    policies that let users write completions, user_stats or
--    user_achievements directly can't survive under another name.
--    check_in, undo_check_in and unlock_achievement (created above, in
--    the same transaction) replace those writes.
-- ------------------------------------------------------------
DO $$
DECLARE
  pol RECORD;
BEGIN
  FOR pol IN
    SELECT policyname, tablename FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('user_profiles', 'user_stats', 'habits', 'completions',
                        'categories', 'achievements', 'user_achievements')
  LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, pol.tablename);
  END LOOP;
END $$;

-- User Profiles Policies
CREATE POLICY "Users can view own profile" ON public.user_profiles
  FOR SELECT USING (auth.uid() = user_id);

CREATE POLICY "Users can update own profile" ON public.user_profiles
  FOR UPDATE USING (auth.uid() = user_id);

-- User Stats Policies (read-only: points change only through check_in,
-- undo_check_in and unlock_achievement)
CREATE POLICY "Users can view own stats" ON public.user_stats
  FOR SELECT USING (auth.uid() = user_id);

-- Habits Policies
CREATE POLICY "Users can view own habits" ON public.habits
  FOR SELECT USING (auth.uid() = user_id);

CREATE POLICY "Users can create own habits" ON public.habits
  FOR INSERT WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update own habits" ON public.habits
  FOR UPDATE USING (auth.uid() = user_id);

CREATE POLICY "Users can delete own habits" ON public.habits
  FOR DELETE USING (auth.uid() = user_id);

-- Completions Policies (read-only: written by check_in / undo_check_in)
CREATE POLICY "Users can view own completions" ON public.completions
  FOR SELECT USING (auth.uid() = user_id);

-- Categories Policies
CREATE POLICY "Users can view own categories" ON public.categories
  FOR SELECT USING (auth.uid() = user_id);

CREATE POLICY "Users can create own categories" ON public.categories
  FOR INSERT WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update own categories" ON public.categories
  FOR UPDATE USING (auth.uid() = user_id);

CREATE POLICY "Users can delete own categories" ON public.categories
  FOR DELETE USING (auth.uid() = user_id);

-- Achievements Policies (master list, readable by any signed-in user)
CREATE POLICY "Authenticated users can view achievements" ON public.achievements
  FOR SELECT USING (auth.role() = 'authenticated');

-- User Achievements Policies (read-only: written by unlock_achievement)
CREATE POLICY "Users can view own achievements" ON public.user_achievements
  FOR SELECT USING (auth.uid() = user_id);

COMMIT;

-- Make the API (PostgREST) see the new functions right away
NOTIFY pgrst, 'reload schema';
