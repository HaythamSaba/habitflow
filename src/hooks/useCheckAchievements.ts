import { useEffect } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { useAuth } from "./useAuth";
import { useHabits } from "./useHabits";
import { unlockEarnedAchievements } from "@/lib/achievementUnlocks";
import { showAchievementToast } from "@/lib/achievementNotification";

/**
 * Catch-up achievement check, mounted once in App: on sign-in, and when the
 * number of active habits changes (e.g. the "create N habits" achievements).
 *
 * Check-ins are NOT handled here: useToggleCompletion checks achievements
 * after the server saves a check-in and announces them in the check-in toast
 * (audit R4). Reacting to the completions cache here would unlock from
 * optimistic, unsaved data.
 */
export function useCheckAchievements() {
  const { user } = useAuth();
  const queryClient = useQueryClient();
  const { habits, isLoading } = useHabits();
  const userId = user?.id;
  const activeHabitCount = habits.filter((habit) => !habit.archived).length;

  useEffect(() => {
    if (!userId || isLoading) return;

    unlockEarnedAchievements(queryClient, userId)
      .then((unlocked) => unlocked.forEach(showAchievementToast))
      .catch((error) => {
        console.error("Achievement check failed:", error);
      });
  }, [queryClient, userId, isLoading, activeHabitCount]);
}
