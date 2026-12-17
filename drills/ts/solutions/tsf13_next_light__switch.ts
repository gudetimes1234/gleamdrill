export type Light = "green" | "yellow" | "red";

export function next(light: Light): Light {
  switch (light) {
    case "green":
      return "yellow";
    case "yellow":
      return "red";
    case "red":
      return "green";
    default: {
      // If a new colour is added to Light, this line stops compiling.
      const unhandled: never = light;
      throw new Error(`unknown light: ${unhandled}`);
    }
  }
}

export function canGo(light: Light): boolean {
  return light === "green";
}

export function after(light: Light, steps: number): Light {
  let current = light;
  for (let i = 0; i < steps % 3; i++) {
    current = next(current);
  }
  return current;
}
