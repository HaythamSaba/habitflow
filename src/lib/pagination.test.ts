import { describe, expect, it, vi } from "vitest";
import { fetchAllPages } from "./pagination";

describe("fetchAllPages", () => {
  const rows = (from: number, count: number) =>
    Array.from({ length: count }, (_, i) => ({ n: from + i }));

  /** A fake table of `total` rows that serves inclusive ranges */
  const tableOf = (total: number) =>
    vi.fn(async (from: number, to: number) =>
      rows(from, Math.max(0, Math.min(to, total - 1) - from + 1)),
    );

  it("keeps fetching until a page comes back short", async () => {
    const fetchPage = tableOf(5);

    const result = await fetchAllPages(fetchPage, 2);

    expect(result.map((r) => r.n)).toEqual([0, 1, 2, 3, 4]);
    expect(fetchPage.mock.calls).toEqual([
      [0, 1],
      [2, 3],
      [4, 5],
    ]);
  });

  it("stops after one request when there's less than a page", async () => {
    const fetchPage = vi.fn(async () => rows(0, 3));
    expect(await fetchAllPages(fetchPage, 1000)).toHaveLength(3);
    expect(fetchPage).toHaveBeenCalledTimes(1);
  });

  it("asks for one more page when the last one is exactly full", async () => {
    const fetchPage = vi.fn(async (from: number) =>
      from === 0 ? rows(0, 2) : [],
    );
    expect(await fetchAllPages(fetchPage, 2)).toHaveLength(2);
    expect(fetchPage).toHaveBeenCalledTimes(2);
  });

  it("returns more than 1000 rows with the default page size", async () => {
    const fetchPage = tableOf(2500);

    const result = await fetchAllPages(fetchPage);

    expect(result).toHaveLength(2500);
    expect(fetchPage.mock.calls).toEqual([
      [0, 999],
      [1000, 1999],
      [2000, 2999],
    ]);
  });

  it("passes errors on", async () => {
    const fetchPage = vi.fn(async () => {
      throw new Error("network down");
    });
    await expect(fetchAllPages(fetchPage, 2)).rejects.toThrow("network down");
  });
});
