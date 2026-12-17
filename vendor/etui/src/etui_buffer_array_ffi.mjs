// JavaScript cell storage.
//
// A Buffer is immutable from Gleam's side, so a write has to leave the old
// value intact. etui 2.0.0 did that by copying the whole array on every
// write (`set`, and `draft` for each `set_string`, `clear`, `blit` and
// `set_style`), so a frame cost one full copy per write: a 200x60 screen
// drawn with a few hundred `set_string` calls copied 12,000 cells a few
// hundred times.
//
// Vendored change (see VENDORED.md): a version tree in the style of Baker's
// persistent arrays. The newest version of a store owns its data array and
// is written in place. The version it replaces becomes "stale": it keeps a
// pointer to the newer version and a log of the old values the write
// replaced, so it still reads as it was. A write costs the cells written,
// not the whole buffer. Reading or writing a stale version first rebuilds it
// into an array of its own (one copy), so every version keeps its value
// whatever is done to the others.
//
// Versions point only at newer ones, so a version nobody holds is garbage
// along with its log. To bound what a held version can keep alive, a store
// takes at most `LOG_LIMIT * size` logged cells; the write after that starts
// a fresh store with one copy.

import { isEqual, toList } from "./gleam.mjs";
import { graphemes as stdlibGraphemes } from "../gleam_stdlib/gleam_stdlib.mjs";

const LOG_LIMIT = 4;

class Store {
  constructor(data) {
    this.data = data;
    this.logged = 0;
  }
}

class CellArray {
  constructor(store, size, defaultValue) {
    // The data, while this is the newest version of its store; null once
    // stale.
    this.store = store;
    // While stale: the newer version, and [index, old, index, old, …], the
    // values this version had where the newer one was written.
    this.next = null;
    this.log = null;
    this.size = size;
    this.defaultValue = defaultValue;
  }

  // Gleam's `==` calls this: two arrays are equal when their cells are.
  equals(other) {
    if (!(other instanceof CellArray)) return false;
    if (this.size !== other.size) return false;
    if (!isEqual(this.defaultValue, other.defaultValue)) return false;
    const a = current(this);
    const b = current(other);
    for (let i = 0; i < this.size; i++) {
      if (a[i] !== b[i] && !isEqual(a[i], b[i])) return false;
    }
    return true;
  }
}

// The version's data, rebuilt into an array of its own first if stale.
function current(arr) {
  if (arr.next !== null) materialize(arr);
  return arr.store.data;
}

// A stale version becomes the newest version of a store of its own: the
// newest data down its chain, with each log undone, nearest last.
function materialize(arr) {
  const chain = [];
  let v = arr;
  while (v.next !== null) {
    chain.push(v);
    v = v.next;
  }
  const data = v.store.data.slice();
  for (let j = chain.length - 1; j >= 0; j--) {
    const log = chain[j].log;
    // The first entry for an index is the value before any write: last wins.
    for (let k = log.length - 2; k >= 0; k -= 2) data[log[k]] = log[k + 1];
  }
  arr.store = new Store(data);
  arr.next = null;
  arr.log = null;
}

// A new version to write into, and the log that keeps `arr` as it was (null
// when the new version got a copy of its own and `arr` is left untouched).
function advance(arr) {
  if (arr.next !== null) materialize(arr);
  const store = arr.store;
  if (store.logged >= LOG_LIMIT * arr.size) {
    const fresh = new Store(store.data.slice());
    return { root: new CellArray(fresh, arr.size, arr.defaultValue), log: null };
  }
  const root = new CellArray(store, arr.size, arr.defaultValue);
  arr.store = null;
  arr.next = root;
  arr.log = [];
  return { root, log: arr.log };
}

// Cheap identity test: true when the two are the same object, false when they
// merely might be equal. Callers fall back to a structural compare.
export function same(a, b) {
  return a === b;
}

export function make(size, defaultValue) {
  return new CellArray(
    new Store(new Array(size).fill(defaultValue)),
    size,
    defaultValue,
  );
}

export function get(index, arr) {
  if (index >= 0 && index < arr.size) return current(arr)[index];
  return arr.defaultValue;
}

export function set(index, value, arr) {
  if (index < 0 || index >= arr.size) return arr;
  const { root, log } = advance(arr);
  const store = root.store;
  if (log !== null) {
    log.push(index, store.data[index]);
    store.logged += 1;
  }
  store.data[index] = value;
  return root;
}

// A run of writes into one new version. The draft never escapes the function
// that made it; `commit` hands back the new version.
export function draft(arr) {
  const { root, log } = advance(arr);
  return {
    root,
    store: root.store,
    data: root.store.data,
    log,
    size: arr.size,
    defaultValue: arr.defaultValue,
  };
}

export function draftSet(index, value, d) {
  if (index >= 0 && index < d.size) {
    if (d.log !== null) {
      d.log.push(index, d.data[index]);
      d.store.logged += 1;
    }
    d.data[index] = value;
  }
  return d;
}

export function draftGet(index, d) {
  if (index >= 0 && index < d.size) return d.data[index];
  return d.defaultValue;
}

export function commit(d) {
  return d.root;
}

// A string's graphemes, as `string.to_graphemes` gives them. Every ASCII
// character is a grapheme of its own except CR LF, which is one, so ASCII
// with no CR splits by character and skips the segmenter, which is most of
// the cost of writing a string.
const plainAscii = /^[\x00-\x0c\x0e-\x7f]*$/;

export function graphemes(str) {
  if (plainAscii.test(str)) return toList(str.split(""));
  return stdlibGraphemes(str);
}
