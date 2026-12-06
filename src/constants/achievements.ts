/**
 * Achievement categories, in the order the Achievements page shows them as
 * filter tabs. Every row in the achievements table must use one of these
 * (src/supabase/seed.test.ts checks src/supabase/seed.sql against this list).
 */
export const ACHIEVEMENT_CATEGORIES = [
  "completion",
  "streak",
  "points",
  "habit",
  "special",
] as const;
