import { PGlite } from "@electric-sql/pglite";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import schemaSql from "./schema.sql?raw";
import { getBestStreaks, getHabitStreaks, STREAK_FREEZE_START } from "../lib/streaks";
import { checkAchievementCondition } from "../lib/achievements";
import { Completion, Habit } from "@/types";

/**
 * The achievement and streak rules exist twice: in TypeScript (lib/streaks.ts,
 * lib/achievements.ts) for the screen, and in SQL (schema.sql) so the
 * database can refuse unearned unlocks. These tests load the real schema into
 * PGlite (Postgres compiled to WebAssembly) and check that both copies agree,
 * so changing a rule or a number (8 AM, the freeze date…) on one side only
 * fails here. They also check what a signed-in user can and can't write.
 */

// Both sides must use the same local day. Node on Windows ignores the TZ
// variable, so use whatever zone this machine runs in.
const TZ = Intl.DateTimeFormat().resolvedOptions().timeZone;
const USER_ID = "11111111-1111-1111-1111-111111111111";
const CONDITION_TYPES = [
  "total_completions",
  "current_streak",
  "total_habits",
  "early_completion",
  "late_completion",
  "perfect_day",
  "speed_completion",
];
const TRIALS = 40;
const DAYS_BACK = 40;
const SETUP_TIMEOUT_MS = 30_000;
const TEST_TIMEOUT_MS = 120_000;

/** Stand-ins for what Supabase provides: auth.uid(), auth.users and its roles. */
const SUPABASE_STUBS = `
  CREATE ROLE anon;
  CREATE ROLE authenticated;
  CREATE SCHEMA auth;
  CREATE TABLE auth.users (id uuid PRIMARY KEY, email text, raw_user_meta_data jsonb);
  CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
    AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
  CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql AS $$ SELECT 'authenticated' $$;
  CREATE FUNCTION uuid_generate_v4() RETURNS uuid LANGUAGE sql AS $$ SELECT gen_random_uuid() $$;
`;

/** Small seeded PRNG (mulberry32), so a failing case can be reproduced. */
function seededRandom(seed: number): () => number {
  let state = seed;
  return () => {
    state = (state + 0x6d2b79f5) | 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

let db: PGlite;

async function createHabit(targetCount: number, archived = false): Promise<string> {
  const { rows } = await db.query<{ id: string }>(
    `INSERT INTO habits (user_id, name, icon, color, frequency, target_count, archived)
     VALUES ($1, 'Habit', 'x', '#000000', 'daily', $2, $3) RETURNING id`,
    [USER_ID, targetCount, archived],
  );
  return rows[0].id;
}

/** Inserts check-ins `daysBack` local days ago at local `HH:MM` times. */
async function addCheckIns(habitId: string, daysBack: number[], times: string[]) {
  if (daysBack.length === 0) return;
  await db.query(
    `INSERT INTO completions (habit_id, user_id, completed_at)
     SELECT $1, $2, (((NOW() AT TIME ZONE $3)::date - back) + at_time::time) AT TIME ZONE $3
     FROM unnest($4::int[], $5::text[]) AS entries(back, at_time)`,
    [habitId, USER_ID, TZ, daysBack, times],
  );
}

async function loadUserData() {
  const habits = (
    await db.query<Habit>("SELECT * FROM habits WHERE user_id = $1", [USER_ID])
  ).rows.map((habit) => ({ ...habit, created_at: new Date(habit.created_at).toISOString() }));
  const completions = (
    await db.query<Completion>("SELECT * FROM completions WHERE user_id = $1", [USER_ID])
  ).rows.map((c) => ({ ...c, completed_at: new Date(c.completed_at).toISOString() }));
  return { habits, completions };
}

async function sqlHabitStreak(habit: Habit): Promise<number> {
  const { rows } = await db.query<{ streak: number }>(
    "SELECT habit_current_streak($1, $2, $3) AS streak",
    [habit.id, habit.target_count, TZ],
  );
  return rows[0].streak;
}

beforeAll(async () => {
  db = new PGlite();
  await db.exec(SUPABASE_STUBS);
  // PGlite has no extensions to install; uuid_generate_v4 is stubbed above
  await db.exec(schemaSql.replace(/^CREATE EXTENSION.*$/m, ""));
  await db.exec(`
    GRANT USAGE ON SCHEMA public, auth TO authenticated;
    GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
  `);
  await db.query("INSERT INTO auth.users (id, email) VALUES ($1, 'test@example.com')", [USER_ID]);
  await db.query("UPDATE user_profiles SET timezone = $1 WHERE user_id = $2", [TZ, USER_ID]);
  await db.query("SELECT set_config('test.uid', $1, false)", [USER_ID]);
}, SETUP_TIMEOUT_MS);

afterAll(async () => {
  await db.close();
});

describe("achievement rules in SQL match the app's", () => {
  it(
    "agrees on streaks and every condition for random histories",
    async () => {
      const random = seededRandom(20261204);
      const pick = (n: number) => Math.floor(random() * n);
      const mismatches: string[] = [];

      for (let trial = 0; trial < TRIALS; trial++) {
        await db.query("DELETE FROM habits WHERE user_id = $1", [USER_ID]);

        const habitCount = 1 + pick(6);
        for (let h = 0; h < habitCount; h++) {
          const habitId = await createHabit(1 + pick(3), pick(5) === 0);
          const density = random();
          const daysBack: number[] = [];
          const times: string[] = [];
          for (let back = 0; back <= DAYS_BACK; back++) {
            if (random() > density) continue;
            for (let k = 0, count = 1 + pick(3); k < count; k++) {
              daysBack.push(back);
              times.push(`${String(pick(24)).padStart(2, "0")}:${String(pick(60)).padStart(2, "0")}`);
            }
          }
          await addCheckIns(habitId, daysBack, times);

          // Sometimes a first check-in 2 or 15 minutes after creation (speed)
          if (pick(4) === 0) {
            await addMinutesAfterCreation(habitId, pick(2) ? 2 : 15);
          }
        }

        const { habits, completions } = await loadUserData();
        const activeHabits = habits.filter((habit) => !habit.archived);

        for (const habit of habits) {
          const sql = await sqlHabitStreak(habit);
          const app = getHabitStreaks(habit, completions).current;
          if (sql !== app) mismatches.push(`trial ${trial}: streak sql=${sql} app=${app}`);
        }

        // Fed the same way as buildAchievementStats (lib/achievementUnlocks.ts)
        const stats = {
          totalCompletions: completions.length,
          currentStreak: getBestStreaks(activeHabits, completions).current,
          totalPoints: 0,
          totalHabits: activeHabits.length,
          completions,
          habits: activeHabits,
        };
        for (const conditionType of CONDITION_TYPES) {
          const { rows } = await db.query<{ value: number }>(
            "SELECT achievement_value($1) AS value",
            [conditionType],
          );
          for (const threshold of [1, 3, 7]) {
            const app = checkAchievementCondition(
              {
                id: "a", key: "k", name: "n", emoji: "e", category: "c",
                condition_type: conditionType, condition_value: threshold, points_reward: 0,
              },
              stats,
            ).unlocked;
            const sql = rows[0].value >= threshold;
            if (sql !== app) {
              mismatches.push(`trial ${trial}: ${conditionType} >= ${threshold} sql=${sql} app=${app}`);
            }
          }
        }
      }

      expect(mismatches).toEqual([]);
    },
    TEST_TIMEOUT_MS,
  );

  /**
   * A daily run from 3 days before the freeze start date until today, missing
   * the single day `missedBack` days ago. Returns [sql, app] current streaks.
   */
  async function streakWithOneGap(missedBack: number): Promise<[number, number, number[]]> {
    await db.query("DELETE FROM habits WHERE user_id = $1", [USER_ID]);
    const habitId = await createHabit(1);
    const daysBack: number[] = [];
    for (let back = 0; back <= daysSinceFreezeStart() + 3; back++) {
      if (back !== missedBack) daysBack.push(back);
    }
    await addCheckIns(habitId, daysBack, daysBack.map(() => "12:00"));
    const { habits, completions } = await loadUserData();
    return [await sqlHabitStreak(habits[0]), getHabitStreaks(habits[0], completions).current, daysBack];
  }

  it(
    "agrees on the first day a streak freeze can cover",
    async () => {
      const startBack = daysSinceFreezeStart();

      // Missing exactly the start date: frozen, the whole run counts
      const [sqlOnStart, appOnStart, daysOnStart] = await streakWithOneGap(startBack);
      expect(sqlOnStart).toBe(appOnStart);
      expect(appOnStart).toBe(daysOnStart.length);

      // Missing the day before it: not frozen, the run stops at the gap
      const [sqlBefore, appBefore, daysBefore] = await streakWithOneGap(startBack + 1);
      expect(sqlBefore).toBe(appBefore);
      expect(appBefore).toBe(daysBefore.filter((back) => back < startBack + 1).length);
    },
    TEST_TIMEOUT_MS,
  );

  it(
    "agrees at the edges of the time and count rules",
    async () => {
      /** SQL value and app result for one condition at threshold 1. */
      async function both(conditionType: string): Promise<[boolean, boolean]> {
        const { habits, completions } = await loadUserData();
        const activeHabits = habits.filter((habit) => !habit.archived);
        const app = checkAchievementCondition(
          {
            id: "a", key: "k", name: "n", emoji: "e", category: "c",
            condition_type: conditionType, condition_value: 1, points_reward: 0,
          },
          {
            totalCompletions: completions.length,
            currentStreak: 0,
            totalPoints: 0,
            totalHabits: activeHabits.length,
            completions,
            habits: activeHabits,
          },
        ).unlocked;
        const { rows } = await db.query<{ value: number }>(
          "SELECT achievement_value($1) AS value",
          [conditionType],
        );
        return [rows[0].value >= 1, app];
      }

      const cases: { label: string; type: string; setup: () => Promise<void>; expected: boolean }[] = [
        { label: "07:59 is early", type: "early_completion", expected: true,
          setup: async () => addCheckIns(await createHabit(1), [1], ["07:59"]) },
        { label: "08:00 isn't early", type: "early_completion", expected: false,
          setup: async () => addCheckIns(await createHabit(1), [1], ["08:00"]) },
        { label: "21:59 isn't late", type: "late_completion", expected: false,
          setup: async () => addCheckIns(await createHabit(1), [1], ["21:59"]) },
        { label: "22:00 is late", type: "late_completion", expected: true,
          setup: async () => addCheckIns(await createHabit(1), [1], ["22:00"]) },
        { label: "4 minutes after creation is speedy", type: "speed_completion", expected: true,
          setup: async () => addMinutesAfterCreation(await createHabit(1), 4) },
        { label: "6 minutes after creation isn't", type: "speed_completion", expected: false,
          setup: async () => addMinutesAfterCreation(await createHabit(1), 6) },
        { label: "4 habits done in a day isn't a perfect day", type: "perfect_day", expected: false,
          setup: async () => allDoneYesterday(4) },
        { label: "5 habits done in a day is a perfect day", type: "perfect_day", expected: true,
          setup: async () => allDoneYesterday(5) },
      ];

      for (const { label, type, setup, expected } of cases) {
        await db.query("DELETE FROM habits WHERE user_id = $1", [USER_ID]);
        await setup();
        const [sql, app] = await both(type);
        expect({ label, sql, app }).toEqual({ label, sql: expected, app: expected });
      }
    },
    TEST_TIMEOUT_MS,
  );
});

/** Whole local days from the freeze start date to today. */
function daysSinceFreezeStart(): number {
  const freezeStart = new Date(`${STREAK_FREEZE_START}T12:00:00`);
  return Math.round((Date.now() - freezeStart.getTime()) / 86_400_000);
}

async function addMinutesAfterCreation(habitId: string, minutes: number) {
  await db.query(
    `INSERT INTO completions (habit_id, user_id, completed_at)
     SELECT id, user_id, created_at + make_interval(mins => $2) FROM habits WHERE id = $1`,
    [habitId, minutes],
  );
}

async function allDoneYesterday(habitCount: number) {
  for (let i = 0; i < habitCount; i++) {
    await addCheckIns(await createHabit(1), [1], ["12:00"]);
  }
}

describe("what a signed-in user can write", () => {
  /** Runs `sql` with the permissions of a normal signed-in user (RLS applies). */
  async function asUser<T>(sql: string, params: unknown[] = []) {
    await db.exec("SET ROLE authenticated");
    try {
      return await db.query<T>(sql, params);
    } finally {
      await db.exec("RESET ROLE");
    }
  }

  const points = async () =>
    (
      await db.query<{ total_points: number }>(
        "SELECT total_points FROM user_stats WHERE user_id = $1",
        [USER_ID],
      )
    ).rows[0].total_points;

  let habitId: string;
  let firstAchievementId: string;
  let farAchievementId: string;

  beforeAll(async () => {
    await db.query("DELETE FROM habits WHERE user_id = $1", [USER_ID]);
    habitId = await createHabit(2);
    const { rows } = await db.query<{ id: string; key: string }>(`
      INSERT INTO achievements
        (key, name, description, emoji, category, condition_type, condition_value, points_reward, rarity)
      VALUES
        ('test-first', 'First', 'd', 'e', 'c', 'total_completions', 1, 50, 'common'),
        ('test-far', 'Far', 'd', 'e', 'c', 'total_completions', 1000, 500, 'epic')
      RETURNING id, key`);
    firstAchievementId = rows.find((row) => row.key === "test-first")!.id;
    farAchievementId = rows.find((row) => row.key === "test-far")!.id;
  });

  it("can't write check-ins, points or unlocks directly", async () => {
    await expect(
      asUser("INSERT INTO completions (habit_id, user_id) VALUES ($1, $2)", [habitId, USER_ID]),
    ).rejects.toThrow(/row-level security/);
    const update = await asUser("UPDATE user_stats SET total_points = 99999 WHERE user_id = $1", [USER_ID]);
    expect(update.affectedRows).toBe(0);
    await expect(asUser("SELECT increment_user_points($1, 5)", [USER_ID])).rejects.toThrow(/does not exist/);
    await expect(asUser("SELECT achievement_value('total_completions')")).rejects.toThrow(/permission denied/);
  });

  it("checks in up to the daily target, then refuses", async () => {
    const before = await points();
    await asUser("SELECT check_in($1)", [habitId]);
    await asUser("SELECT check_in($1)", [habitId]);
    await expect(asUser("SELECT check_in($1)", [habitId])).rejects.toThrow(/Daily target already reached/);
    expect(await points()).toBe(before + 20);
  });

  it("unlocks only earned achievements, paying the bonus once", async () => {
    const before = await points();
    const unlock = (id: string) =>
      asUser<{ unlocked: boolean }>("SELECT unlock_achievement($1) AS unlocked", [id]);

    expect((await unlock(firstAchievementId)).rows[0].unlocked).toBe(true);
    expect((await unlock(firstAchievementId)).rows[0].unlocked).toBe(false);
    expect(await points()).toBe(before + 50);
    await expect(unlock(farAchievementId)).rejects.toThrow(/not earned/);
  });

  it("can't backdate a habit, raise its target past 10 or save an unknown time zone", async () => {
    await asUser("UPDATE habits SET created_at = '2020-01-01' WHERE id = $1", [habitId]);
    const { rows } = await db.query<{ created_at: string }>(
      "SELECT created_at FROM habits WHERE id = $1",
      [habitId],
    );
    expect(new Date(rows[0].created_at).getFullYear()).not.toBe(2020);
    await expect(
      asUser("UPDATE habits SET target_count = 50 WHERE id = $1", [habitId]),
    ).rejects.toThrow(/habits_target_count_range/);
    await expect(
      asUser("UPDATE user_profiles SET timezone = 'Mars/Base' WHERE user_id = $1", [USER_ID]),
    ).rejects.toThrow(/time zone/);
  });

  it("undoes a check-in with its points, but can't delete one directly", async () => {
    const before = await points();
    const { rows } = await db.query<{ id: string }>(
      "SELECT id FROM completions WHERE habit_id = $1 ORDER BY completed_at LIMIT 1",
      [habitId],
    );
    await asUser("SELECT undo_check_in($1)", [rows[0].id]);
    expect(await points()).toBe(before - 10);

    await asUser("DELETE FROM completions WHERE habit_id = $1", [habitId]);
    const left = await db.query<{ n: number }>(
      "SELECT COUNT(*)::int AS n FROM completions WHERE habit_id = $1",
      [habitId],
    );
    expect(left.rows[0].n).toBe(1);
  });
});
