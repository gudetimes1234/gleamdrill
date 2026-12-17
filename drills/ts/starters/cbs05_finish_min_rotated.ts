// Finish. findMin(nums) returns the smallest value in nums: a list sorted
// ascending with no repeats, then rotated, so [0, 1, 2, 4, 5, 6, 7] may
// arrive as [4, 5, 6, 7, 0, 1, 2]. It must take O(log n) time. Comparing
// nums[mid] with nums[right] tells you which side of the drop mid is on.
// Fill in the two TODOs.
export function findMin(nums) {
  let left = 0;
  let right = nums.length - 1;
  while (left < right) {
    const mid = Math.floor((left + right) / 2);
    if (nums[mid] > nums[right]) {
      // TODO: mid is before the drop. Where can the minimum be?
    } else {
      // TODO: mid is after the drop, and might be the minimum itself.
    }
  }
  return nums[left];
}
