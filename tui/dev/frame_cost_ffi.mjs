import { writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

export function setEnv(name, value) {
  process.env[name] = value;
  return undefined;
}

export function sleep(ms) {
  return new Promise((resolve) => setTimeout(() => resolve(undefined), ms));
}

export function exit(code) {
  process.exit(code);
}

// A screen like nvim's, `cols` by `rows`, as the bytes a program would write:
// dim line numbers, code in several colours a line, a highlighted cursor
// line, a reverse-video status line and a command line. Written to a file so
// `cat` can play it into a pane's terminal. Returns the file's path.
export function nvimScreen(cols, rows) {
  const esc = "\x1b[";
  const colours = [
    `${esc}38;2;203;166;247m`, // keyword
    `${esc}38;2;205;214;244m`, // name
    `${esc}38;2;166;227;161m`, // string
    `${esc}38;2;250;179;135m`, // number
    `${esc}38;2;147;153;178m`, // punctuation
    `${esc}38;2;137;180;250m`, // function
  ];
  const words = ["def", "binary_search", "(", "nums", ",", "target", ")", ":",
    "left", "=", "0", "right", "len", "while", "<=", "mid", "//", "2",
    "if", "return", "\"found\"", "else", "-", "1"];
  let out = `${esc}H${esc}2J`;
  for (let y = 0; y < rows - 2; y++) {
    out += `${esc}${y + 1};1H`;
    const cursorLine = y === 5;
    out += cursorLine ? `${esc}48;2;49;50;68m` : `${esc}49m`;
    out += `${esc}38;5;242m${String(y + 1).padStart(4)} `;
    let used = 5;
    const indent = (y % 4) * 4;
    out += " ".repeat(indent);
    used += indent;
    let i = y;
    while (used < cols - 12) {
      const word = words[i % words.length];
      out += colours[i % colours.length] + word + " ";
      used += word.length + 1;
      i += 3;
    }
    out += `${esc}0m`;
  }
  const status = " NORMAL  solution.py  python  utf-8  6:12  Top ";
  out += `${esc}${rows - 1};1H${esc}7m${status.padEnd(cols).slice(0, cols)}${esc}0m`;
  out += `${esc}${rows};1H${esc}38;5;250m"solution.py" 40L, 1203B written${esc}0m`;
  out += `${esc}6;10H`;
  const dir = mkdtempSync(join(tmpdir(), "frame-cost-"));
  const path = join(dir, "screen.txt");
  writeFileSync(path, out);
  return path;
}
