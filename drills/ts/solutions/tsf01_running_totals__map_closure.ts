// The callback closes over `total`; an assignment returns the value assigned.
export function runningTotals(nums: number[]): number[] {
  let total = 0;
  return nums.map((n) => (total += n));
}
