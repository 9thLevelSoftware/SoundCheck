/**
 * Turn a list's `sort` and `order` into a safe ORDER BY.
 *
 * `sort` is a key of `columns`; a leading "-" means descending, as the app
 * sends it. Anything else falls back to the name. The id at the end keeps equal
 * rows in one order, so that paging neither repeats nor skips any.
 */
export function listOrder(
  sort: string | undefined,
  order: string | undefined,
  columns: Record<string, string>
): string {
  const descending = order === 'desc' || (sort?.startsWith('-') ?? false);
  const key = sort?.replace(/^-/, '') ?? 'name';
  const column = new Map(Object.entries(columns)).get(key) ?? 'name';
  return `${column} ${descending ? 'DESC' : 'ASC'} NULLS LAST, id`;
}

/** The values of a comma-separated filter. */
export function filterValues(value: string | undefined): string[] {
  return (value ?? '')
    .split(',')
    .map((part) => part.trim())
    .filter(Boolean);
}
