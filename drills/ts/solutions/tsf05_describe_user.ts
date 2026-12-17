export type User = { name: string; role?: string; tags?: string[] };

// Defaults in the destructure apply only when the field is undefined.
export function describe({ name, role = "member", tags = [] }: User): string {
  const shown = name.trim() === "" ? "anonymous" : name.trim();
  const hashtags = tags.map((tag) => ` #${tag}`).join("");
  return `${shown} (${role})${hashtags}`;
}
