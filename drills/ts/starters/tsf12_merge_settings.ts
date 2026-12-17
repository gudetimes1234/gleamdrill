export type Notifications = { email: boolean; push: boolean };
export type Settings = { theme: "light" | "dark"; fontSize: number; notifications: Notifications };
export type Overrides = {
  theme?: Settings["theme"];
  fontSize?: number;
  notifications?: Partial<Notifications>;
};

// Practise: object spread, why it is only one level deep, Partial<T>, and
// Object.entries / Object.fromEntries. Never change base or overrides.
export function withOverrides(base: Settings, overrides: Overrides): Settings {
  // todo
  return base;
}
