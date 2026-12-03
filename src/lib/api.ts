import { Category, Completion } from "@/types";
import { supabase } from "./supabase";
import { getLocalDayRange } from "./dates";

/**
 * Saves the browser's IANA time zone (e.g. "Europe/Berlin") on the profile
 * when it differs. check_in uses it to find the user's local day.
 */
export async function syncUserTimeZone(userId: string, timeZone: string): Promise<void> {
  const { error } = await supabase
    .from("user_profiles")
    .update({ timezone: timeZone })
    .eq("user_id", userId)
    .neq("timezone", timeZone);

  if (error) throw new Error(error.message);
}

export async function getHabits(userId: string | undefined) {
  const { data, error } = await supabase
    .from("habits")
    .select("*")
    .eq("user_id", userId)
    .order("position", { ascending: true });

  if (error) throw error;
  return data;
}

export async function createHabit(
  userId: string,
  habitData: {
    name: string;
    description?: string;
    icon: string;
    color: string;
    frequency: "daily" | "weekly" | "custom";
    target_count: number;
    category_id?: string | null;
  },
) {
  const { data, error } = await supabase
    .from("habits")
    .insert({
      user_id: userId,
      name: habitData.name,
      description: habitData.description || null,
      icon: habitData.icon,
      color: habitData.color,
      frequency: habitData.frequency,
      target_count: habitData.target_count,
      category_id: habitData.category_id || null,
      archived: false,
      position: 0,
    })
    .select()
    .single();

  if (error) throw new Error(error.message);
  return data;
}

// Permanently delete a habit. Its completions are removed by the
// ON DELETE CASCADE on completions.habit_id. Use archiveHabit to hide it instead.
export async function deleteHabit(habitId: string, userId: string) {
  const { data, error } = await supabase
    .from("habits")
    .delete()
    .eq("id", habitId)
    .eq("user_id", userId)
    .select("id");

  if (error) throw new Error(error.message);
  // RLS filters rows instead of erroring, so an empty result means nothing was deleted
  if (!data || data.length === 0) {
    throw new Error("Habit not found or could not be deleted");
  }
  return data[0];
}

export async function updateHabit(
  habitId: string,
  userId: string,
  updates: {
    name?: string;
    description?: string | null;
    icon?: string;
    color?: string;
    frequency?: "daily" | "weekly" | "custom";
    target_count?: number;
    frequency_days?: number[] | null;
    category_id?: string | null;
  },
) {
  const { data, error } = await supabase
    .from("habits")
    .update({
      ...updates,
      updated_at: new Date().toISOString(),
    })
    .eq("id", habitId)
    .eq("user_id", userId)
    .select()
    .single();

  if (error) throw new Error(error.message);
  return data;
}

/**
 * Check in once: saves the completion and adds its points in one database
 * transaction (the check_in RPC in supabase/schema.sql), so a check-in is
 * never saved without its points. The user comes from the session.
 */
export async function checkIn(
  habitId: string,
  /** Omit for now; pass a timestamp to log a missed day (yesterday) */
  completedAt?: string,
): Promise<Completion> {
  const { data, error } = await supabase.rpc("check_in", {
    p_habit_id: habitId,
    ...(completedAt ? { p_completed_at: completedAt } : {}),
  });

  if (error) throw new Error(error.message);
  return data as Completion;
}

/** Undo one check-in: deletes it and removes its points, atomically. */
export async function undoCheckIn(completionId: string): Promise<void> {
  const { error } = await supabase.rpc("undo_check_in", {
    p_completion_id: completionId,
  });

  if (error) throw new Error(error.message);
}

export async function getTodayCompletions(userId: string, day: Date = new Date()) {
  // Bounds of the user's local day, not the UTC date
  const { start, end } = getLocalDayRange(day);

  const { data, error } = await supabase
    .from("completions")
    .select("*")
    .eq("user_id", userId)
    .gte("completed_at", start)
    .lte("completed_at", end)
    .order("completed_at", { ascending: false });

  if (error) throw new Error(error.message);
  return data || [];
}

export async function getUserStats(userId: string) {
  const { data, error } = await supabase
    .from("user_stats")
    .select("*")
    .eq("user_id", userId)
    .single();

  if (error) {
    console.error("getUserStats error:", error);
    throw new Error(error.message);
  }

  return data;
}

/*
 * ============================================
 * ACHIEVEMENT API FUNCTIONS
 * ============================================
 */

export async function getAllAchievements() {
  const { data, error } = await supabase
    .from("achievements")
    .select("*")
    .order("sort_order", { ascending: true });

  if (error) throw new Error(error.message);
  return data || [];
}

export async function getUserAchievements(userId: string) {
  const { data, error } = await supabase
    .from("user_achievements")
    .select(
      `
      *,
      achievement:achievements(*)
    `,
    )
    .eq("user_id", userId);

  if (error) throw new Error(error.message);
  return data || [];
}

/**
 * Unlocks an achievement for the signed-in user and adds its bonus points,
 * in one database transaction (unlock_achievement in schema.sql). The server
 * re-checks the condition against saved data and reads the points from the
 * achievements table; it throws "Achievement not earned yet" if the check
 * fails. Resolves to false when it was already unlocked.
 */
export async function unlockAchievement(achievementId: string): Promise<boolean> {
  const { data, error } = await supabase.rpc("unlock_achievement", {
    p_achievement_id: achievementId,
  });

  if (error) throw new Error(error.message);
  return data === true;
}

export async function updateUserProfile(displayName: string) {
  const { data, error } = await supabase.auth.updateUser({
    data: { display_name: displayName },
  });

  if (error) throw new Error(error.message);
  return data;
}

// ==================== CATEGORIES ====================
export async function fetchCategories(userId: string): Promise<Category[]> {
  const { data, error } = await supabase
    .from("categories")
    .select("*")
    .eq("user_id", userId)
    .order("created_at", { ascending: true });

  if (error) throw new Error(error.message);
  return data;
}

export async function createCategory(categoryData: {
  name: string;
  color: string;
  icon: string;
}): Promise<Category> {
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    throw new Error("User not authenticated");
  }

  const { data, error } = await supabase
    .from("categories")
    .insert({
      user_id: user.id,
      name: categoryData.name,
      color: categoryData.color,
      icon: categoryData.icon,
    })
    .select()
    .single();

  if (error) throw new Error(error.message);
  return data;
}

export async function updateCategory(
  categoryId: string,
  userId: string,
  updates: {
    name?: string;
    color?: string;
    icon?: string;
  },
): Promise<Category> {
  const { data, error } = await supabase
    .from("categories")
    .update(updates)
    .eq("id", categoryId)
    .eq("user_id", userId)
    .select()
    .single();

  if (error) throw new Error(error.message);
  return data;
}

export async function deleteCategory(
  categoryId: string,
  userId: string,
): Promise<void> {
  const { error } = await supabase
    .from("categories")
    .delete()
    .eq("id", categoryId)
    .eq("user_id", userId);

  if (error) throw new Error(error.message);
}

export async function archiveHabit(habitId: string, userId: string) {
  const { data, error } = await supabase
    .from("habits")
    .update({ archived: true })
    .eq("id", habitId)
    .eq("user_id", userId);

  if (error) throw new Error(error.message);
  return data;
}

export async function restoreHabit(habitId: string, userId: string) {
  const { data, error } = await supabase
    .from("habits")
    .update({ archived: false })
    .eq("id", habitId)
    .eq("user_id", userId);

  if (error) throw new Error(error.message);
  return data;
}
