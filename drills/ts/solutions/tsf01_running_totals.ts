// A `let` for the number that changes, a `const` for the list you fill.
export function runningTotals(nums: number[]): number[] {
  const totals: number[] = [];
  let total = 0;
  for (const n of nums) {
    total += n;
    totals.push(total);
  }
  return totals;
}
