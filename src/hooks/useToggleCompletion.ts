import { useEffect, useRef } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useAuth } from "./useAuth";
import { useTodayKey } from "./useTodayKey";
import { checkIn, undoCheckIn } from "@/lib/api";
import {
  POINTS_PER_COMPLETION,
  calculateLevel,
  getLevelData,
} from "@/lib/points";
import { isNewPerfectDay } from "@/lib/analytics";
import { celebrate } from "@/lib/celebration";
import { showCheckInToast } from "@/lib/checkInToasts";
import {
  achievementCelebrationLine,
  unlockEarnedAchievements,
} from "@/lib/achievementUnlocks";
import { showAchievementToast } from "@/lib/achievementNotification";
import { Completion, Habit } from "@/types";
import { toast } from "react-hot-toast";

/**
 * What to do, decided by the caller from what the user sees. `completedAt`
 * is set only for a missed day logged late (yesterday, audit R1); without it
 * the check-in is for now.
 */
export type ToggleCompletionVariables =
  | { habit: Habit; action: "add"; completedAt?: string }
  | {
      habit: Habit;
      action: "remove";
      completionId: string;
      completedAt?: string;
    };

type UserStatsCache = { total_points: number } & Record<string, unknown>;

/**
 * Adds or removes one check-in. The UI updates instantly (optimistic) and
 * rolls back if the server rejects the change; every outcome ends with a
 * refetch so the screen matches what was saved.
 */
export function useToggleCompletion() {
  const { user } = useAuth();
  const queryClient = useQueryClient();
  const userId = user?.id;
  // Must match useCompletions' key, which includes the local day
  const todayKey = ["completions", userId, useTodayKey()];
  const allKey = ["all-completions", userId];
  const statsKey = ["user-stats", userId];
  const habitsKey = ["habits", userId];

  // The Undo button in the toast calls back into this mutation
  const mutateRef = useRef<(variables: ToggleCompletionVariables) => void>(
    () => {},
  );
  // Counts this hook's toggles, so a late achievement result can tell
  // whether a newer toggle (e.g. Undo) has replaced the toast since
  const toggleSeqRef = useRef(0);

  const mutation = useMutation({
    mutationFn: async (
      variables: ToggleCompletionVariables,
    ): Promise<Completion | null> => {
      if (!user) throw new Error("Not authenticated");

      // One RPC each: the check-in and its points change succeed or fail
      // together (one database transaction), so they can't drift apart
      if (variables.action === "add") {
        return checkIn(variables.habit.id, variables.completedAt);
      }

      await undoCheckIn(variables.completionId);
      return null;
    },

    onMutate: async (variables) => {
      await Promise.all(
        [todayKey, allKey, statsKey].map((queryKey) =>
          queryClient.cancelQueries({ queryKey }),
        ),
      );

      const previousToday =
        queryClient.getQueryData<Completion[]>(todayKey) ?? [];
      const previousAll = queryClient.getQueryData<Completion[]>(allKey);
      const previousStats = queryClient.getQueryData<UserStatsCache>(statsKey);

      const tempId = `temp-${crypto.randomUUID()}`;
      // A late log for yesterday isn't part of today's list
      const isPastDay = !!variables.completedAt;
      let update: (list: Completion[]) => Completion[];
      if (variables.action === "add") {
        const now = new Date().toISOString();
        const completedAt = variables.completedAt ?? now;
        const optimistic: Completion = {
          id: tempId,
          habit_id: variables.habit.id,
          user_id: userId ?? "",
          completed_at: completedAt,
          notes: null,
          mood_rating: null,
          created_at: now,
        };
        // Newest first, matching the server's ordering
        update = (list) =>
          [optimistic, ...list].sort((a, b) =>
            b.completed_at.localeCompare(a.completed_at),
          );
      } else {
        update = (list) => list.filter((c) => c.id !== variables.completionId);
      }

      const nextToday = isPastDay ? previousToday : update(previousToday);
      queryClient.setQueryData<Completion[]>(todayKey, nextToday);
      queryClient.setQueryData<Completion[]>(allKey, (old) =>
        old ? update(old) : old,
      );

      const delta =
        variables.action === "add"
          ? POINTS_PER_COMPLETION
          : -POINTS_PER_COMPLETION;
      queryClient.setQueryData<UserStatsCache>(statsKey, (old) =>
        old ? { ...old, total_points: old.total_points + delta } : old,
      );

      // Did this change complete every active habit for today?
      const activeHabits = (
        queryClient.getQueryData<Habit[]>(habitsKey) ?? []
      ).filter((habit) => !habit.archived);

      // Did this check-in's points reach a new level? Celebrated in
      // onSuccess, only once the server has saved it
      const levelBefore = previousStats
        ? calculateLevel(previousStats.total_points)
        : null;
      const levelAfter = previousStats
        ? calculateLevel(previousStats.total_points + delta)
        : null;
      const reachedLevel =
        levelBefore !== null && levelAfter !== null && levelAfter > levelBefore
          ? levelAfter
          : null;

      return {
        seq: ++toggleSeqRef.current,
        previousToday,
        previousAll,
        previousStats,
        tempId,
        becamePerfectDay: isNewPerfectDay(activeHabits, previousToday, nextToday),
        habitCount: activeHabits.length,
        reachedLevel,
      };
    },

    onSuccess: (completion, variables, context) => {
      // Swap the temporary row for the saved one so later removals use a real id
      if (variables.action === "add" && completion?.id && context) {
        const swap = (list?: Completion[]) =>
          list?.map((c) => (c.id === context.tempId ? completion : c));
        queryClient.setQueryData<Completion[]>(todayKey, swap);
        queryClient.setQueryData<Completion[]>(allKey, swap);
      }

      // Undo keeps the day: undoing a late log for yesterday removes that
      // one, and undoing its removal logs yesterday again
      const { completedAt } = variables;
      const undo: ToggleCompletionVariables | null =
        variables.action === "remove"
          ? { habit: variables.habit, action: "add", completedAt }
          : completion?.id
            ? {
                habit: variables.habit,
                action: "remove",
                completionId: completion.id,
                completedAt,
              }
            : null;

      // Perfect day and level-up go into the check-in toast itself, so one
      // check-in shows one toast (with Undo) instead of a stack of three
      const celebrations: string[] = [];
      if (context?.becamePerfectDay) {
        const count = context.habitCount;
        celebrations.push(
          `Perfect day! All ${count} ${count === 1 ? "habit" : "habits"} done`,
        );
      }
      if (context?.reachedLevel) {
        const level = getLevelData(context.reachedLevel);
        celebrations.push(
          `Level up! You're now Level ${level.level}: ${level.label} ${level.emoji}`,
        );
      }

      const toastOptions = {
        habitId: variables.habit.id,
        habitName: variables.habit.name,
        added: variables.action === "add",
        points: POINTS_PER_COMPLETION,
        isYesterday: !!completedAt,
        onUndo: undo ? () => mutateRef.current(undo) : undefined,
      };
      showCheckInToast({ ...toastOptions, celebrations });

      // One confetti burst, even when a level-up and a perfect day coincide
      if (celebrations.length > 0) {
        celebrate();
      }

      // Achievements (audit R4): checked now that the check-in is saved,
      // against server data, and added to this same toast. Not awaited, so
      // the next tap isn't blocked while the check runs.
      if (variables.action === "add" && userId) {
        const seq = context?.seq;
        unlockEarnedAchievements(queryClient, userId)
          .then((unlocked) => {
            if (unlocked.length === 0) return;
            // A newer tap on this habit (e.g. Undo) owns the toast by now,
            // so announce the unlock on its own instead of overwriting it
            if (seq !== toggleSeqRef.current) {
              unlocked.forEach(showAchievementToast);
              return;
            }
            showCheckInToast({
              ...toastOptions,
              celebrations: [
                ...celebrations,
                ...unlocked.map(achievementCelebrationLine),
              ],
            });
            if (celebrations.length === 0) celebrate();
          })
          .catch((error) => {
            console.error("Achievement check failed:", error);
          });
      }
    },

    onError: (error, _variables, context) => {
      // The RPC is all-or-nothing, so on failure nothing changed on the
      // server: roll back the check-in and the points together
      if (context) {
        queryClient.setQueryData(statsKey, context.previousStats);
        queryClient.setQueryData(todayKey, context.previousToday);
        queryClient.setQueryData(allKey, context.previousAll);
      }
      toast.error(`Failed to update habit: ${error.message}`);
    },

    // Refetch after every outcome so the UI matches what was saved
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ["habits"] });
      queryClient.invalidateQueries({ queryKey: ["completions"] });
      queryClient.invalidateQueries({ queryKey: ["all-completions"] });
      queryClient.invalidateQueries({ queryKey: ["user-stats"] });
    },
  });

  useEffect(() => {
    mutateRef.current = mutation.mutate;
  }, [mutation.mutate]);

  return mutation;
}
