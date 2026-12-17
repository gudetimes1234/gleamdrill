// Fix. search(nums, target) returns the index of target in nums, or -1. nums
// was sorted ascending with no repeats and then rotated, so [4, 5, 6, 7, 0,
// 1, 2] is possible. Each step, one of the two halves around mid is sorted:
// if target is inside that sorted half, search it, and otherwise search the
// other one. On some short ranges it throws away the half that holds the
// target. Run it, read which cases fail, then fix it.
export function search(nums, target) {
  let left = 0;
  let right = nums.length - 1;
  while (left <= right) {
    const mid = Math.floor((left + right) / 2);
    if (nums[mid] === target) return mid;
    if (nums[left] < nums[mid]) {
      // left..mid is sorted.
      if (nums[left] <= target && target < nums[mid]) {
        right = mid - 1;
      } else {
        left = mid + 1;
      }
    } else {
      // mid..right is sorted.
      if (nums[mid] < target && target <= nums[right]) {
        left = mid + 1;
      } else {
        right = mid - 1;
      }
    }
  }
  return -1;
}
