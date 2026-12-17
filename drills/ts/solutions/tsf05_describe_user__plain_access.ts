export type User = { name: string; role?: string; tags?: string[] };

// No destructuring: read each field, fill gaps with ?? and ||.
export function describe(user: User): string {
  const name = user.name.trim() || "anonymous";
  const role = user.role ?? "member";
  let text = name + " (" + role + ")";
  for (const tag of user.tags ?? []) {
    text += " #" + tag;
  }
  return text;
}
