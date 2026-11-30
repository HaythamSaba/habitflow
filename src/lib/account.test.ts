import { describe, expect, it, vi } from "vitest";

// account.ts imports the Supabase client, which needs env vars; the
// functions tested here don't touch it
vi.mock("./supabase", () => ({ supabase: {} }));

import { exportFileName } from "./account";

describe("exportFileName", () => {
  it("uses the local date", () => {
    expect(exportFileName(new Date(2026, 10, 17, 23, 30))).toBe(
      "habitflow-export-2026-11-17.json",
    );
  });
});
