// One `let` declared before the branches, so it still exists after them.
export function label(score: number): string {
  let result: string;
  if (!Number.isInteger(score) || score < 0 || score > 100) {
    result = "invalid";
  } else if (score < 50) {
    result = "fail";
  } else if (score < 80) {
    result = "pass";
  } else {
    result = "distinction";
  }
  return result;
}
