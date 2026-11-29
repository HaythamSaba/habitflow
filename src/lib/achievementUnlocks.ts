import { QueryClient } from "@tanstack/react-query";
import { Completion, Habit } from "@/types";
import { getAchievementsToUnlock } from "./achievements";
import {
  getAllAchievements,
  getUserAchievements,
  getUserStats,
  unlockAchievement,
} from "./api";
import { getBestStreaks } from "./streaks";

/**
 * Unlocking achievements from SAVED data only (audit R4). Check-ins update
 * the cache optimistically, so checking the cache directly could unlock an
 * achievement (and award its bonus) for a check-in the server then rejects.
 * Here the check runs after a check-in is confirmed, against fresh server
 * data, and runs are queued so two checks can't unlock the same one twice.
 */

/** Optimistic rows from useToggleCompletion have ids like "temp-…" */
const isSaved = (completion: Pick<Completion, "id">) =>
  !completion.id.startsWith("temp-");

export interface UnlockedAchievement {
  id: string;
  name: string;
  emoji: string;
  description: string;
  points_reward: number;
  rarity: string;
}

/** Stats the unlock conditions are checked against (lib/achievements.ts). */
export function buildAchievementStats(
  habits: Habit[],
  completions: Completion[],
  totalPoints: number,
  today: Date = new Date(),
) {
  const activeHabits = habits.filter((habit) => !habit.archived);
  const saved = completions.filter(isSaved);
  return {
    totalCompletions: saved.length,
    currentStreak: getBestStreaks(activeHabits, saved, today).current,
    totalPoints,
    totalHabits: activeHabits.length,
    completions: saved,
    habits: activeHabits,
  };
}

/** One line in the check-in toast, e.g. "Achievement unlocked: 🔥 On Fire · +50 pts" */
export function achievementCelebrationLine(
  achievement: Pick<UnlockedAchievement, "emoji" | "name" | "points_reward">,
): string {
  const bonus =
    achievement.points_reward > 0 ? ` · +${achievement.points_reward} pts` : "";
  return `Achievement unlocked: ${achievement.emoji} ${achievement.name}${bonus}`;
}

async function runUnlockCheck(
  queryClient: QueryClient,
  userId: string,
): Promise<UnlockedAchievement[]> {
  const habitsKey = ["habits", userId];
  const completionsKey = ["all-completions", userId];

  // Refetch through the queries' own fetchers, so the cache (and the
  // screen) end up on the saved data too
  await Promise.all([
    queryClient.refetchQueries({ queryKey: habitsKey, exact: true }),
    queryClient.refetchQueries({ queryKey: completionsKey, exact: true }),
  ]);
  const [allAchievements, userAchievements, stats] = await Promise.all([
    queryClient.fetchQuery({
      queryKey: ["achievements"],
      queryFn: getAllAchievements,
    }),
    // Straight from the server: points and unlocks must not be optimistic
    getUserAchievements(userId),
    getUserStats(userId),
  ]);

  const toUnlock = getAchievementsToUnlock(
    allAchievements,
    userAchievements.map((ua) => ua.achievement_id),
    buildAchievementStats(
      queryClient.getQueryData<Habit[]>(habitsKey) ?? [],
      queryClient.getQueryData<Completion[]>(completionsKey) ?? [],
      stats?.total_points ?? 0,
    ),
  );

  // One failed unlock shouldn't stop the rest
  const unlocked: UnlockedAchievement[] = [];
  for (const achievement of toUnlock) {
    try {
      const result = await unlockAchievement(userId, achievement.id);
      if (!result.alreadyUnlocked) {
        unlocked.push(
          (result.data?.achievement ?? achievement) as UnlockedAchievement,
        );
      }
    } catch (error) {
      console.error(`Failed to unlock achievement ${achievement.id}:`, error);
    }
  }

  if (unlocked.length > 0) {
    // New unlocks and their bonus points
    queryClient.invalidateQueries({ queryKey: ["user-achievements"] });
    queryClient.invalidateQueries({ queryKey: ["user-stats"] });
  }
  return unlocked;
}

let queue: Promise<unknown> = Promise.resolve();

/**
 * Checks saved data and unlocks every achievement now earned. Resolves with
 * the newly unlocked ones (empty if none). Calls run one at a time.
 */
export function unlockEarnedAchievements(
  queryClient: QueryClient,
  userId: string,
): Promise<UnlockedAchievement[]> {
  const run = queue.then(() => runUnlockCheck(queryClient, userId));
  // A failed run mustn't block the ones queued after it
  queue = run.catch(() => undefined);
  return run;
}
