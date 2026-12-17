// Fix. searchInsert(nums, target) returns the index of target in nums, sorted
// ascending with no repeats, or the index where it would be inserted to keep
// nums sorted. The answer can be any index from 0 to nums.length. One case
// comes back one short. Run it, read which, then fix it.
export function searchInsert(nums, target) {
  let left = 0;
  let right = nums.length - 1;
  while (left < right) {
    const mid = Math.floor((left + right) / 2);
    if (nums[mid] < target) {
      left = mid + 1;
    } else {
      right = mid;
    }
  }
  return left;
}
