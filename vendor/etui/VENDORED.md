# etui, vendored

- **Upstream:** etui 2.0.0 by lupodevelop, MIT (`LICENSE`), from hex.pm
  (`https://repo.hex.pm/tarballs/etui-2.0.0.tar`, outer checksum
  `01FCE15C3F5F1ED509A0144E99675BC5F3F533951058B379A61316EFD813CD56`,
  the one `tui/manifest.toml` locked before). Source:
  https://github.com/lupodevelop/etui
- **Used by:** `tui/`, as a path dependency (`etui = { path = "../vendor/etui" }`).
- **Why:** on JavaScript every buffer write copied the whole cell array, so
  a frame cost one copy of the screen per `set_string`.

## What differs from the hex package

1. **Removed:** the Erlang the hex package ships compiled from the Gleam
   sources (`src/etui.erl`, `src/etui@*.erl`, `src/etui.app.src`,
   `include/*.hrl`). Gleam builds those itself. The hand-written Erlang FFI
   files are kept.
2. **`src/etui_buffer_array_ffi.mjs` (JavaScript only):** the cell array is a
   persistent array in the style of Baker's trick. The newest version of a
   store is written in place; the version it replaced keeps a pointer to the
   newer one and a log of the values it overwrote, and is rebuilt into an
   array of its own (one copy) the first time it is read or written again.
   So `set_string`, `set_cell`, `clear`, `blit` and `set_style` cost the
   cells they write, not a copy of the buffer, and every old buffer still
   reads as it was. A store holds at most 4 × its size in logged cells
   before the next write starts a fresh copy, which bounds what a held old
   buffer keeps alive. `CellArray` has an `equals` method so Gleam's `==` on
   two buffers still compares cells.
3. **`src/etui/buffer.gleam`:** the comment on `Draft` describes the above,
   and string writes split their text with `graphemes`, which on JavaScript
   splits plain ASCII with no CR by character instead of running the
   grapheme segmenter (each such character is a grapheme of its own; CR LF,
   one grapheme, still goes to the segmenter). Erlang keeps
   `string.to_graphemes`.

The public API and its semantics are unchanged: buffers stay immutable
values. Erlang is untouched.

## Updating

Download the new tarball, unpack `contents.tar.gz` over this folder, delete
the compiled Erlang as in 1, then re-apply 2 and 3 (compare
`etui_buffer_array_ffi.mjs` and `buffer.gleam` with upstream's first). Run `tui/`'s checks: the
render snapshots (`tui/test/birdie_snapshots`) must not change, and
`gleam run -m frame_cost` in `tui/` shows the cost.
