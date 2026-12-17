import { Ok, Error } from "./gleam.mjs";

// The first grapheme and the rest, for typing a line key by key.
export function pop(text) {
  const [first, ...rest] = [...new Intl.Segmenter().segment(text)].map((s) => s.segment);
  return first === undefined ? new Error(undefined) : new Ok([first, rest.join("")]);
}

export function setEnv(name, value) {
  if (value === "") delete process.env[name];
  else process.env[name] = value;
  return undefined;
}

export function sleep(ms) {
  return new Promise((resolve) => setTimeout(() => resolve(undefined), ms));
}

// The variable's value, or "" when it is not set.
export function getEnv(name) {
  return process.env[name] ?? "";
}

// Runs `f`, and says whether it panicked: so a test can try every snapshot
// before it fails, and one run leaves every changed frame to review.
export function attempt(f) {
  try {
    f();
    return new Ok(undefined);
  } catch (error) {
    return new Error(String(error?.message ?? error));
  }
}
