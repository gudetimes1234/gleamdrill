// Fix. search(nums, target) returns the index of target in nums, sorted
// ascending with no repeats, or -1 when it is not there. It finds some
// targets, and on others the loop never ends. Run it, read which cases stop,
// then fix it.
export function search(nums, target) {
  let left = 0;
  let right = nums.length - 1;
  while (left <= right) {
    const mid = Math.floor((left + right) / 2);
    if (nums[mid] === target) return mid;
    if (nums[mid] < target) {
      left = mid;
    } else {
      right = mid - 1;
    }
  }
  return -1;
}
