import { describe, expect, it, vi } from "vitest";

// The module imports the API layer, which needs the Supabase env vars;
// the pure functions tested here don't touch it
vi.mock("./api", () => ({}));

import {
  achievementCelebrationLine,
  buildAchievementStats,
} from "./achievementUnlocks";
import { Completion, Habit } from "@/types";

const local = (d: number, h = 12) => new Date(2026, 10, d, h);

const habit = (id: string, archived = false) =>
  ({
    id,
    target_count: 1,
    archived,
    created_at: local(1).toISOString(),
  }) as Habit;

const completion = (id: string, habitId: string, day: number) =>
  ({
    id,
    habit_id: habitId,
    completed_at: local(day).toISOString(),
  }) as Completion;

describe("buildAchievementStats", () => {
  it("ignores check-ins that haven't been saved yet", () => {
    const stats = buildAchievementStats(
      [habit("read")],
      [
        completion("c1", "read", 10),
        completion("temp-123", "read", 11), // optimistic, not saved
      ],
      100,
      local(11, 18),
    );
    expect(stats.totalCompletions).toBe(1);
    expect(stats.completions.map((c) => c.id)).toEqual(["c1"]);
  });

  it("counts only active habits and their streaks", () => {
    const stats = buildAchievementStats(
      [habit("read"), habit("old", true)],
      [
        completion("c1", "read", 9),
        completion("c2", "read", 10),
        completion("c3", "old", 8),
        completion("c4", "old", 9),
        completion("c5", "old", 10),
      ],
      0,
      local(10, 18),
    );
    expect(stats.totalHabits).toBe(1);
    expect(stats.habits.map((h) => h.id)).toEqual(["read"]);
    expect(stats.currentStreak).toBe(2);
  });

  it("passes the saved points through", () => {
    expect(buildAchievementStats([], [], 250).totalPoints).toBe(250);
  });
});

describe("achievementCelebrationLine", () => {
  it("names the achievement and its bonus", () => {
    expect(
      achievementCelebrationLine({ emoji: "🔥", name: "On Fire", points_reward: 50 }),
    ).toBe("Achievement unlocked: 🔥 On Fire · +50 pts");
  });

  it("leaves out a zero bonus", () => {
    expect(
      achievementCelebrationLine({ emoji: "🌱", name: "First Step", points_reward: 0 }),
    ).toBe("Achievement unlocked: 🌱 First Step");
  });
});
