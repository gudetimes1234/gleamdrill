// Finish. firstPosition(nums, target) returns the index of the first copy of
// target in nums, sorted ascending with repeats allowed, or -1 when it is not
// there. The search keeps left <= answer <= right with right starting one past
// the end, and stops when the range is empty. Fill in the two TODOs.
export function firstPosition(nums, target) {
  let left = 0;
  let right = nums.length;
  while (left < right) {
    const mid = Math.floor((left + right) / 2);
    if (nums[mid] < target) {
      // TODO: nums[mid] is too small, so the first copy is after mid.
    } else {
      // TODO: mid may be the first copy. Shrink the range without losing it.
    }
  }
  return left < nums.length && nums[left] === target ? left : -1;
}
