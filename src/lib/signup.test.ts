import { describe, expect, it } from "vitest";
import {
  EMAIL_CONFIRMATION_PATH,
  getConfirmationEmail,
  getSignupRedirect,
} from "./signup";

const EMAIL = "new.user@example.com";
const USER = { id: "user-1" };
const SESSION = { access_token: "token", user: USER };

describe("getSignupRedirect", () => {
  it("goes to the dashboard when signUp returns a session (confirmation off)", () => {
    expect(getSignupRedirect({ user: USER, session: SESSION }, EMAIL)).toEqual({
      to: "/dashboard",
    });
  });

  it("goes to the confirmation page, email in router state, when there's a user but no session", () => {
    expect(getSignupRedirect({ user: USER, session: null }, EMAIL)).toEqual({
      to: EMAIL_CONFIRMATION_PATH,
      state: { email: EMAIL },
    });
  });

  it("never puts the email in the path", () => {
    const redirect = getSignupRedirect({ user: USER, session: null }, EMAIL);
    expect(redirect?.to).not.toContain("@");
    expect(redirect?.to).not.toContain("?");
  });

  it("doesn't navigate when signUp returns neither a user nor a session", () => {
    expect(getSignupRedirect({ user: null, session: null }, EMAIL)).toBeNull();
  });
});

describe("getConfirmationEmail", () => {
  it("reads the email from router state", () => {
    expect(getConfirmationEmail({ email: EMAIL })).toBe(EMAIL);
  });

  it("returns null when the state is missing or malformed", () => {
    expect(getConfirmationEmail(null)).toBeNull();
    expect(getConfirmationEmail(undefined)).toBeNull();
    expect(getConfirmationEmail("new.user@example.com")).toBeNull();
    expect(getConfirmationEmail({})).toBeNull();
    expect(getConfirmationEmail({ email: 42 })).toBeNull();
    expect(getConfirmationEmail({ email: "  " })).toBeNull();
  });
});
