// Finish. reportsByManager(rows) turns a flat list of { id, managerId } rows
// into a Map from every employee's id to the ids of their direct reports, in
// list order. Everyone gets an entry, [] when nobody reports to them.
// managerId is null at the top, and a managerId that names nobody also
// counts as the top. Fill in the TODO.
export function reportsByManager(rows) {
  const reports = new Map();
  for (const { id } of rows) reports.set(id, []);
  for (const { id, managerId } of rows) {
    // TODO: add id to its manager's list, unless the manager is null or names nobody.
  }
  return reports;
}
