import { useQuery } from "@tanstack/react-query";
import { useAuth } from "./useAuth";
import { supabase } from "@/lib/supabase";
import { fetchAllPages } from "@/lib/pagination";
import { Completion } from "@/types";

/**
 * Every completion the user has, newest first. Paged, because Supabase caps a
 * request at 1000 rows and achievements, streaks and stats need them all.
 */
async function fetchAllCompletions(userId: string): Promise<Completion[]> {
  return fetchAllPages(async (from, to) => {
    const { data, error } = await supabase
      .from("completions")
      .select("*")
      .eq("user_id", userId)
      .order("completed_at", { ascending: false })
      // Tie-breaker, so rows with the same timestamp keep one order across pages
      .order("id", { ascending: false })
      .range(from, to);

    if (error) throw error;
    return data ?? [];
  });
}

export function useAllCompletions() {
  const { user } = useAuth();

  const {
    data: completions,
    isLoading,
    error,
  } = useQuery<Completion[]>({
    queryKey: ["all-completions", user?.id],
    queryFn: async () => {
      if (!user) throw new Error("User not authenticated");
      return fetchAllCompletions(user.id);
    },
    enabled: !!user,
  });

  return {
    completions: completions || [],
    isLoading,
    error,
  };
}