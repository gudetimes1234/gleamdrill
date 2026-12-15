export type Notifications = { email: boolean; push: boolean };
export type Settings = { theme: "light" | "dark"; fontSize: number; notifications: Notifications };
export type Overrides = {
  theme?: Settings["theme"];
  fontSize?: number;
  notifications?: Partial<Notifications>;
};

// Every field built by hand: new objects all the way down.
export function withOverrides(base: Settings, overrides: Overrides): Settings {
  const n = overrides.notifications ?? {};
  return {
    theme: overrides.theme ?? base.theme,
    fontSize: overrides.fontSize ?? base.fontSize,
    notifications: {
      email: n.email ?? base.notifications.email,
      push: n.push ?? base.notifications.push,
    },
  };
}
