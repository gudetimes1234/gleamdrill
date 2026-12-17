export function search(nums, target) {
  return halve(nums, target, 0, nums.length - 1);
}

function halve(nums, target, left, right) {
  if (left > right) return -1;
  const mid = Math.floor((left + right) / 2);
  if (nums[mid] === target) return mid;
  if (nums[mid] < target) return halve(nums, target, mid + 1, right);
  return halve(nums, target, left, mid - 1);
}
