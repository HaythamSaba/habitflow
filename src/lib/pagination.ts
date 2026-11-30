/** Supabase returns at most 1000 rows per request, so bigger reads are paged. */
export const PAGE_SIZE = 1000;

/**
 * Calls `fetchPage(from, to)` (inclusive range) until a page comes back short.
 * The query behind it needs a unique, stable order, or paging can skip or
 * repeat rows.
 */
export async function fetchAllPages<T>(
  fetchPage: (from: number, to: number) => Promise<T[]>,
  pageSize: number = PAGE_SIZE,
): Promise<T[]> {
  const rows: T[] = [];
  for (let from = 0; ; from += pageSize) {
    const page = await fetchPage(from, from + pageSize - 1);
    rows.push(...page);
    if (page.length < pageSize) return rows;
  }
}
