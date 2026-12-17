export type Light = "green" | "yellow" | "red";

// A lookup table, like Snake's OPPOSITE: the rules are data.
const NEXT: Record<Light, Light> = { green: "yellow", yellow: "red", red: "green" };
const ORDER: Light[] = ["green", "yellow", "red"];

export function next(light: Light): Light {
  return NEXT[light];
}

export function canGo(light: Light): boolean {
  return light === "green";
}

// The cycle repeats every 3 steps, so only steps % 3 of them matter.
export function after(light: Light, steps: number): Light {
  const i = ORDER.indexOf(light);
  return ORDER[(i + steps) % ORDER.length];
}
