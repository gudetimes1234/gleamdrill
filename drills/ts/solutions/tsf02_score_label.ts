// Early returns: each check ends the function, so no variable is needed.
export function label(score: number): string {
  if (!Number.isInteger(score) || score < 0 || score > 100) return "invalid";
  if (score < 50) return "fail";
  if (score < 80) return "pass";
  return "distinction";
}
