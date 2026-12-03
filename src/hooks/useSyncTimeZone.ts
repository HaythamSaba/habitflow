import { useEffect } from "react";
import { useAuthStore } from "@/store/authstore";
import { syncUserTimeZone } from "@/lib/api";

/**
 * Keeps the profile's time zone in step with the browser after sign-in, so
 * the server's daily-target check (check_in) counts the same local day as
 * the app. Reads the store rather than useAuth, which would register
 * another auth listener.
 */
export function useSyncTimeZone(): void {
  const userId = useAuthStore((state) => state.user?.id);

  useEffect(() => {
    if (!userId) return;
    const timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone;
    if (!timeZone) return;

    // Not worth a toast: the server keeps the previous zone until next time
    syncUserTimeZone(userId, timeZone).catch((error: unknown) => {
      console.error("Failed to save time zone:", error);
    });
  }, [userId]);
}
