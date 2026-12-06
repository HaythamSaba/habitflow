-- ============================================
-- HABITFLOW ACHIEVEMENT DEFINITIONS
-- ============================================
-- Run after schema.sql. Safe to run again: rows are matched by key and
-- updated in place, so their ids (and every user's unlocks) are kept.
-- Rows not listed here are left alone.
--
-- condition_type must be one that achievement_value (schema.sql) and
-- checkAchievementCondition (src/lib/achievements.ts) understand, and
-- category one of the Achievements-page tabs (src/constants/achievements.ts).
-- The yes/no types (early_completion, late_completion, perfect_day,
-- speed_completion) are 0 or 1, so their condition_value must be 1.
-- src/supabase/seed.test.ts checks all of this.

INSERT INTO achievements
  (key, name, description, emoji, category, condition_type, condition_value, points_reward, rarity, sort_order)
VALUES
  -- Completion: total check-ins
  ('first_check_in',  'First Step',        'Complete your first check-in', '👣', 'completion', 'total_completions',    1,  10, 'common',     10),
  ('check_ins_10',    'Getting Going',     'Complete 10 check-ins',        '✅', 'completion', 'total_completions',   10,  20, 'common',     20),
  ('check_ins_50',    'Building Momentum', 'Complete 50 check-ins',        '💪', 'completion', 'total_completions',   50,  50, 'rare',       30),
  ('check_ins_100',   'Century',           'Complete 100 check-ins',       '💯', 'completion', 'total_completions',  100, 100, 'rare',       40),
  ('check_ins_500',   'Unstoppable',       'Complete 500 check-ins',       '🏅', 'completion', 'total_completions',  500, 250, 'epic',       50),
  ('check_ins_1000',  'Thousand Strong',   'Complete 1,000 check-ins',     '🏆', 'completion', 'total_completions', 1000, 500, 'legendary',  60),

  -- Streak: best current streak on any active habit
  ('streak_3',        'On a Roll',        'Reach a 3-day streak on any habit',   '🔥', 'streak', 'current_streak',   3,  15, 'common',    110),
  ('streak_7',        'Week Warrior',     'Reach a 7-day streak on any habit',   '📅', 'streak', 'current_streak',   7,  30, 'common',    120),
  ('streak_14',       'Two Weeks Strong', 'Reach a 14-day streak on any habit',  '⚡', 'streak', 'current_streak',  14,  60, 'rare',      130),
  ('streak_30',       'Monthly Master',   'Reach a 30-day streak on any habit',  '🌙', 'streak', 'current_streak',  30, 150, 'epic',      140),
  ('streak_100',      'Hundred Days',     'Reach a 100-day streak on any habit', '💎', 'streak', 'current_streak', 100, 400, 'legendary', 150),

  -- Points: total points
  ('points_100',      'Point Collector', 'Earn 100 points',    '⭐', 'points', 'total_points',   100,  10, 'common',    210),
  ('points_1000',     'Point Hoarder',   'Earn 1,000 points',  '🪙', 'points', 'total_points',  1000,  50, 'rare',      220),
  ('points_5000',     'High Roller',     'Earn 5,000 points',  '💰', 'points', 'total_points',  5000, 150, 'epic',      230),
  ('points_10000',    'Point Legend',    'Earn 10,000 points', '👑', 'points', 'total_points', 10000, 300, 'legendary', 240),

  -- Habit: active (not archived) habits
  ('habits_1',        'Habit Builder',     'Create your first habit', '🌱', 'habit', 'total_habits',  1,  10, 'common', 310),
  ('habits_3',        'Juggler',           'Have 3 active habits',    '🤹', 'habit', 'total_habits',  3,  20, 'common', 320),
  ('habits_5',        'Routine Architect', 'Have 5 active habits',    '🏗️', 'habit', 'total_habits',  5,  50, 'rare',   330),
  ('habits_10',       'Habit Collector',   'Have 10 active habits',   '📚', 'habit', 'total_habits', 10, 100, 'epic',   340),

  -- Special: one-off feats (yes/no rules, so condition_value is 1)
  ('early_bird',      'Early Bird',  'Check in before 8 AM',                                           '🌅', 'special', 'early_completion', 1, 25, 'rare',   410),
  ('night_owl',       'Night Owl',   'Check in at 10 PM or later',                                     '🦉', 'special', 'late_completion',  1, 25, 'rare',   420),
  ('quick_start',     'Quick Start', 'Check in a habit within 5 minutes of creating it',               '🚀', 'special', 'speed_completion', 1, 15, 'common', 430),
  ('perfect_day',     'Perfect Day', 'Check in every active habit on the same day (5 habits or more)', '🌟', 'special', 'perfect_day',      1, 75, 'epic',   440)
ON CONFLICT (key) DO UPDATE SET
  name            = EXCLUDED.name,
  description     = EXCLUDED.description,
  emoji           = EXCLUDED.emoji,
  category        = EXCLUDED.category,
  condition_type  = EXCLUDED.condition_type,
  condition_value = EXCLUDED.condition_value,
  points_reward   = EXCLUDED.points_reward,
  rarity          = EXCLUDED.rarity,
  sort_order      = EXCLUDED.sort_order;
