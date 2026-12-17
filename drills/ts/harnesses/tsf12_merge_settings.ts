import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

const base = (): solution.Settings => ({
  theme: "light",
  fontSize: 14,
  notifications: { email: true, push: false },
});

export function run(): [string, string, string][] {
  if (typeof solution.withOverrides !== "function") throw new Error("__signature_mismatch__");
  const { withOverrides } = solution;
  return [
    ["no overrides", show(base()), attempt(() => withOverrides(base(), {}))],
    ["a top-level field", show({ ...base(), theme: "dark" }), attempt(() => withOverrides(base(), { theme: "dark" }))],
    [
      "one nested field keeps the other",
      show({ ...base(), notifications: { email: true, push: true } }),
      attempt(() => withOverrides(base(), { notifications: { push: true } })),
    ],
    ["undefined leaves the base value", show(base()), attempt(() => withOverrides(base(), { fontSize: undefined }))],
    [
      "undefined inside notifications too",
      show(base()),
      attempt(() => withOverrides(base(), { notifications: { email: undefined } })),
    ],
    [
      "the result shares nothing with base",
      show(base()),
      attempt(() => {
        const b = base();
        const result = withOverrides(b, {});
        result.notifications.email = false;
        result.fontSize = 99;
        return b;
      }),
    ],
    [
      "the overrides are not changed",
      show({ notifications: { push: true } }),
      attempt(() => {
        const overrides = { notifications: { push: true } };
        withOverrides(base(), overrides);
        return overrides;
      }),
    ],
  ];
}
