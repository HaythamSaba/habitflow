import type { PGlite } from "@electric-sql/pglite";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import seedSql from "./seed.sql?raw";
import achievementsSource from "../lib/achievements.ts?raw";
import { ACHIEVEMENT_CATEGORIES } from "@/constants/achievements";
import { createSchemaDatabase } from "./testDatabase";

/**
 * seed.sql holds the achievement definitions (audit R21). These tests load it
 * on top of schema.sql in PGlite and check it against what the app and the
 * database actually handle: every rule type and Achievements-page category
 * has at least one achievement, and no achievement uses a rule type or
 * category nothing understands (it could never unlock, or never show up
 * under a tab). They also check that running seed.sql again is safe.
 */

const SETUP_TIMEOUT_MS = 30_000;

/** Rules that are 0 or 1 (did it happen at least once), so they need condition_value 1. */
const YES_NO_RULE_TYPES = [
  "early_completion",
  "late_completion",
  "perfect_day",
  "speed_completion",
];

interface SeededAchievement {
  id: string;
  key: string;
  category: string;
  condition_type: string;
  condition_value: number;
  points_reward: number;
  sort_order: number;
}

let db: PGlite;

async function loadAchievements(): Promise<SeededAchievement[]> {
  const { rows } = await db.query<SeededAchievement>(
    `SELECT id, key, category, condition_type, condition_value, points_reward, sort_order
     FROM achievements ORDER BY sort_order`,
  );
  return rows;
}

/** Rule types the app's checkAchievementCondition has a case for. */
function appRuleTypes(): string[] {
  return [...achievementsSource.matchAll(/case "([a-z_]+)":/g)].map((m) => m[1]).sort();
}

/** Rule types the database's achievement_value has a branch for (others count as 0). */
async function sqlRuleTypes(): Promise<string[]> {
  const { rows } = await db.query<{ prosrc: string }>(
    "SELECT prosrc FROM pg_proc WHERE proname = 'achievement_value'",
  );
  return [...rows[0].prosrc.matchAll(/WHEN '([a-z_]+)' THEN/g)].map((m) => m[1]).sort();
}

beforeAll(async () => {
  db = await createSchemaDatabase();
  await db.exec(seedSql);
}, SETUP_TIMEOUT_MS);

afterAll(async () => {
  await db.close();
});

describe("seed.sql achievement definitions", () => {
  it("adds achievements", async () => {
    expect((await loadAchievements()).length).toBeGreaterThan(0);
  });

  it("app and database understand the same rule types", async () => {
    const appTypes = appRuleTypes();
    expect(appTypes.length).toBeGreaterThan(0);
    expect(await sqlRuleTypes()).toEqual(appTypes);
  });

  it("has an achievement for every rule type the app checks", async () => {
    const seededTypes = new Set((await loadAchievements()).map((a) => a.condition_type));
    const missing = appRuleTypes().filter((type) => !seededTypes.has(type));
    expect(missing, "rule types with no achievement").toEqual([]);
  });

  it("only uses rule types the database's unlock check understands", async () => {
    const known = new Set(await sqlRuleTypes());
    const unknown = (await loadAchievements())
      .filter((a) => !known.has(a.condition_type))
      .map((a) => `${a.key}: ${a.condition_type}`);
    expect(unknown, "achievements that could never unlock").toEqual([]);
  });

  it("fills every Achievements-page category and uses no others", async () => {
    const achievements = await loadAchievements();
    const seededCategories = new Set(achievements.map((a) => a.category));
    const pageCategories = new Set<string>(ACHIEVEMENT_CATEGORIES);

    const empty = ACHIEVEMENT_CATEGORIES.filter((c) => !seededCategories.has(c));
    const hidden = achievements
      .filter((a) => !pageCategories.has(a.category))
      .map((a) => `${a.key}: ${a.category}`);

    expect(empty, "categories with no achievements").toEqual([]);
    expect(hidden, "achievements under no tab").toEqual([]);
  });

  it("uses thresholds that can be reached", async () => {
    const unreachable = (await loadAchievements())
      .filter((a) =>
        YES_NO_RULE_TYPES.includes(a.condition_type)
          ? a.condition_value !== 1
          : a.condition_value < 1,
      )
      .map((a) => `${a.key}: ${a.condition_type} ${a.condition_value}`);
    const negativeRewards = (await loadAchievements())
      .filter((a) => a.points_reward < 0)
      .map((a) => a.key);

    expect(unreachable).toEqual([]);
    expect(negativeRewards).toEqual([]);
  });

  it("gives every achievement its own sort position", async () => {
    const positions = (await loadAchievements()).map((a) => a.sort_order);
    expect(new Set(positions).size).toBe(positions.length);
  });

  it("can run again: keeps ids and restores edited rows", async () => {
    const before = await loadAchievements();
    const edited = before[0];
    await db.query(
      "UPDATE achievements SET condition_value = 999, points_reward = 0 WHERE id = $1",
      [edited.id],
    );

    await db.exec(seedSql);

    expect(await loadAchievements()).toEqual(before);
  });
});
