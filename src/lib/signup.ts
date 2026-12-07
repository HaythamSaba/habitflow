export const EMAIL_CONFIRMATION_PATH = "/email-confirmation";

/** Router state passed to the email confirmation page (not the URL, so the address isn't logged or shared). */
export interface EmailConfirmationState {
  email: string;
}

export type SignupRedirect =
  | { to: "/dashboard" }
  | { to: typeof EMAIL_CONFIRMATION_PATH; state: EmailConfirmationState };

/**
 * Where to go after supabase.auth.signUp() succeeds.
 * - A session means the user is already signed in (email confirmation is
 *   off in Supabase): go to the dashboard, where the welcome flow starts.
 * - A user without a session means Supabase sent a confirmation email:
 *   show the confirmation page.
 * - Neither: nothing was created, so don't navigate.
 */
export function getSignupRedirect(
  result: { user: object | null; session: object | null },
  email: string,
): SignupRedirect | null {
  if (result.session) return { to: "/dashboard" };
  if (result.user) return { to: EMAIL_CONFIRMATION_PATH, state: { email } };
  return null;
}

/** The email from the confirmation page's router state, or null if it's missing (e.g. opened directly). */
export function getConfirmationEmail(state: unknown): string | null {
  if (typeof state !== "object" || state === null || !("email" in state)) {
    return null;
  }
  const { email } = state;
  return typeof email === "string" && email.trim() !== "" ? email : null;
}
