export type Notifications = { email: boolean; push: boolean };
export type Settings = { theme: "light" | "dark"; fontSize: number; notifications: Notifications };
export type Overrides = {
  theme?: Settings["theme"];
  fontSize?: number;
  notifications?: Partial<Notifications>;
};

/** A copy of obj without the keys whose value is undefined. */
function defined<T extends object>(obj: T): Partial<T> {
  return Object.fromEntries(
    Object.entries(obj).filter(([, value]) => value !== undefined),
  ) as Partial<T>;
}

// Spread copies one level, so the nested object is spread again.
export function withOverrides(base: Settings, overrides: Overrides): Settings {
  const { notifications = {}, ...rest } = overrides;
  return {
    ...base,
    ...defined(rest),
    notifications: { ...base.notifications, ...defined(notifications) },
  };
}
