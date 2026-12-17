// Works. Rewrite it with join.
export function joinIndices(nums) {
  let out = "";
  for (let i = 0; i < nums.length; i++) {
    if (i > 0) out += ",";
    out += nums[i];
  }
  return out;
}
