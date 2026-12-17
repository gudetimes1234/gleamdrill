export function reportsByManager(rows) {
  return new Map(
    rows.map(({ id }) => [id, rows.filter((row) => row.managerId === id).map((row) => row.id)]),
  );
}
