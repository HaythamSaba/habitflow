-- ============================================
-- HABITFLOW DATABASE SCHEMA
-- ============================================

-- Enable UUID extension
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ============================================
-- TABLES
-- ============================================

-- User Profiles
CREATE TABLE user_profiles (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name TEXT,
  avatar_url TEXT,
  timezone TEXT DEFAULT 'UTC',
  theme TEXT DEFAULT 'light',
  notification_enabled BOOLEAN DEFAULT false,
  notification_time TIME,
  week_start_day INTEGER DEFAULT 0,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- User Stats
CREATE TABLE user_stats (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  total_completions INTEGER DEFAULT 0,
  total_points INTEGER DEFAULT 0,
  level INTEGER DEFAULT 1,
  longest_streak INTEGER DEFAULT 0,
  current_streak INTEGER DEFAULT 0,
  habits_created INTEGER DEFAULT 0,
  habits_archived INTEGER DEFAULT 0,
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Habits
CREATE TABLE habits (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  description TEXT,
  icon TEXT NOT NULL,
  color TEXT NOT NULL,
  frequency TEXT NOT NULL CHECK (frequency IN ('daily', 'weekly', 'custom')),
  frequency_days INTEGER[],
  -- 1–10, same as the habit form (src/constants/habits.ts); check_in caps
  -- each day's check-ins at this number
  target_count INTEGER DEFAULT 1 CONSTRAINT habits_target_count_range
    CHECK (target_count BETWEEN 1 AND 10),
  archived BOOLEAN DEFAULT false,
  position INTEGER DEFAULT 0,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Completions
CREATE TABLE completions (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  habit_id UUID NOT NULL REFERENCES habits(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  completed_at TIMESTAMPTZ DEFAULT NOW(),
  notes TEXT,
  mood_rating INTEGER CHECK (mood_rating BETWEEN 1 AND 5),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Categories
CREATE TABLE categories (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  color TEXT NOT NULL,
  icon TEXT NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Habits reference categories; added after the fact via ALTER so the
-- original CREATE TABLE habits statement above doesn't need reordering.
ALTER TABLE habits
  ADD COLUMN category_id UUID REFERENCES categories(id) ON DELETE SET NULL;

-- Achievements (master list, shared across all users)
CREATE TABLE achievements (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  key TEXT UNIQUE NOT NULL,
  name TEXT NOT NULL,
  description TEXT NOT NULL,
  emoji TEXT NOT NULL,
  category TEXT NOT NULL,
  condition_type TEXT NOT NULL,
  condition_value INTEGER NOT NULL,
  points_reward INTEGER DEFAULT 0,
  rarity TEXT NOT NULL CHECK (rarity IN ('common', 'rare', 'epic', 'legendary')),
  sort_order INTEGER DEFAULT 0
);

-- User Achievements (per-user unlock state + progress)
CREATE TABLE user_achievements (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  achievement_id UUID NOT NULL REFERENCES achievements(id) ON DELETE CASCADE,
  unlocked_at TIMESTAMPTZ DEFAULT NOW(),
  progress INTEGER DEFAULT 0,
  UNIQUE (user_id, achievement_id)
);

-- ============================================
-- INDEXES
-- ============================================

CREATE INDEX idx_habits_user_id ON habits(user_id);
CREATE INDEX idx_completions_habit_id ON completions(habit_id);
CREATE INDEX idx_completions_user_id ON completions(user_id);
CREATE INDEX idx_completions_completed_at ON completions(completed_at);
CREATE INDEX idx_categories_user_id ON categories(user_id);
CREATE INDEX idx_user_achievements_user_id ON user_achievements(user_id);
CREATE INDEX idx_user_achievements_achievement_id ON user_achievements(achievement_id);

-- ============================================
-- ROW LEVEL SECURITY (RLS)
-- ============================================

ALTER TABLE user_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_stats ENABLE ROW LEVEL SECURITY;
ALTER TABLE habits ENABLE ROW LEVEL SECURITY;
ALTER TABLE completions ENABLE ROW LEVEL SECURITY;
ALTER TABLE categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_achievements ENABLE ROW LEVEL SECURITY;

-- User Profiles Policies
CREATE POLICY "Users can view own profile" ON user_profiles
  FOR SELECT USING (auth.uid() = user_id);

CREATE POLICY "Users can update own profile" ON user_profiles
  FOR UPDATE USING (auth.uid() = user_id);

-- User Stats Policies
-- Read-only for users: points change only through check_in, undo_check_in
-- and unlock_achievement, so nobody can set their own total_points.
CREATE POLICY "Users can view own stats" ON user_stats
  FOR SELECT USING (auth.uid() = user_id);

-- Habits Policies
CREATE POLICY "Users can view own habits" ON habits
  FOR SELECT USING (auth.uid() = user_id);

CREATE POLICY "Users can create own habits" ON habits
  FOR INSERT WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update own habits" ON habits
  FOR UPDATE USING (auth.uid() = user_id);

CREATE POLICY "Users can delete own habits" ON habits
  FOR DELETE USING (auth.uid() = user_id);

-- Completions Policies
-- Read-only for users: check-ins are added by check_in (which enforces the
-- time window and the daily target) and removed by undo_check_in, each
-- together with its points. Deleting a habit still cascades to them.
CREATE POLICY "Users can view own completions" ON completions
  FOR SELECT USING (auth.uid() = user_id);

-- Categories Policies
CREATE POLICY "Users can view own categories" ON categories
  FOR SELECT USING (auth.uid() = user_id);

CREATE POLICY "Users can create own categories" ON categories
  FOR INSERT WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update own categories" ON categories
  FOR UPDATE USING (auth.uid() = user_id);

CREATE POLICY "Users can delete own categories" ON categories
  FOR DELETE USING (auth.uid() = user_id);

-- Achievements Policies (master list — readable by any authenticated user)
CREATE POLICY "Authenticated users can view achievements" ON achievements
  FOR SELECT USING (auth.role() = 'authenticated');

-- User Achievements Policies
-- Read-only for users: unlocks are written by unlock_achievement, which
-- pays out the bonus points in the same transaction.
CREATE POLICY "Users can view own achievements" ON user_achievements
  FOR SELECT USING (auth.uid() = user_id);

-- ============================================
-- TRIGGERS
-- ============================================

-- Auto-update updated_at timestamp
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_habits_updated_at BEFORE UPDATE ON habits
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_user_profiles_updated_at BEFORE UPDATE ON user_profiles
  FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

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

CREATE TRIGGER habits_server_created_at BEFORE INSERT OR UPDATE ON habits
  FOR EACH ROW EXECUTE FUNCTION public.keep_server_created_at();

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

CREATE TRIGGER user_profiles_valid_timezone
  BEFORE INSERT OR UPDATE OF timezone ON user_profiles
  FOR EACH ROW EXECUTE FUNCTION public.validate_timezone();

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

CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ============================================
-- RPC FUNCTIONS
-- ============================================

-- Unlock one achievement and add its bonus points, in one transaction.
-- The points come from the achievements table, never from the client, and
-- UNIQUE (user_id, achievement_id) means each achievement pays out once.
-- SECURITY DEFINER because users can't write user_achievements or
-- user_stats themselves; everything is scoped to auth.uid().
-- Whether the achievement was earned is still decided in the browser
-- (src/lib/achievements.ts).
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
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT points_reward INTO reward
  FROM achievements WHERE id = p_achievement_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Achievement not found';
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