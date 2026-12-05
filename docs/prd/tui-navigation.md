# Terminal app: navigation and layout

Tracked as T310. The practices this follows are in
`docs/tui-best-practices.md`.

## Why

The terminal app copies the web app's tmux model: `C-a` then a digit to
change screen. In a terminal that is already inside tmux or a multiplexer,
that is a second prefix to remember, and it shows nothing while it waits. A
bare digit only prints a hint saying to press the prefix first.

Four things are wrong today:

- **You cannot tell which keys work.** Each screen's keys are written by hand
  in four places: the handlers in `app.gleam`, the help lists and the status
  bar hints in `view.gleam`, and dim text inside the panes. The text inside
  a pane scrolls away with it.
- **Changing screen takes two steps.**
- **A large terminal is mostly empty.** Panes split by percentage with no
  maximum width, so a short prompt is stretched across the screen.
- **Panes are awkward.** Scrolling runs past the end into a blank pane,
  wrapped code loses its line numbers, and focus moves only one way.

## Decisions

- **Direct keys.** A numbered tab bar on the top row; a bare digit changes
  screen. No prefix in the terminal app.
- **A drill is a mode.** You enter it from study, browse or the queue and
  leave with Esc. Only inside it do `1` to `4` grade. A digit never has two
  meanings on one screen.
- **The web app keeps its tmux model.** Nothing under
  `src/gleamdrill/ui/tmux/` changes. The terminal app still uses its `:`
  command language.
- **One keymap.** Every key is a binding in one table
  (`tui/src/gleamdrill_tui/keymap.gleam`), and the footer and the help are
  drawn from it.

## Target keys

| Where | Keys |
|---|---|
| Any screen | `1`-`5` screens, `:` command, `?` help, `q` quit, `ctrl+c` quit |
| Lists | `j`/`k` and arrows, `g`/`G`, page up and down |
| Study | `enter` start, `s` starter set, `m` more |
| Browse | `/` filter, `a` add, `A` add all, `enter` practise, `esc` clear |
| Queue | `enter` practise, `x` remove |
| Settings | `l`/`o` sign in and out, `n`/`N` new a day, `u` no limit, `r`/`R` reviews a day |
| Drill | `1`-`4` grade, `e`/`E` edit, `r` run, `s` solution, `[` `]` solutions, `n` skip, `tab`/`shift+tab` pane, `esc` back |

Target screen:

```
 1 study  2 browse  3 queue  4 stats  5 settings          gleam-patterns
╭ due today ───────────────────────────────────────────────────────────╮
│ ▶ Opaque types and smart constructors                                │
│   Bool guards                                                        │
╰──────────────────────────────────────────────────────────────────────╯
 ↵ start · m more · s starter set · ? help
```

## Milestones

Each is one sitting and ends in something visible.

1. **Keymap, `Screen` type, generated footer and help.** Behaviour stays the
   same, prefix included, so the existing tests keep checking the rewrite.
   The hints and the `?` help always match the keys that work, and no pane
   carries key hints in its text: a screen's keys sit on its panel's bottom
   border, the grades and `? help` in the status line. One fix rides along:
   `ctrl+c` quits from the command line and after the prefix.
2. **Direct keys.** Digits change screen. The prefix, `armed`, the
   `GLEAMDRILL_PREFIX` variable and the "press the prefix first" hint go.
   `:` and `?` are direct. Esc leaves a drill. Overlays close when the
   screen changes. The prefix tests are rewritten.
3. **Layout.** Render snapshots first, at 60x20, 100x30 and 200x60, so the
   change is reviewable as a diff. Then the tab bar on top with the track on
   the right, breakpoints, and a capped, centred reading width.
4. **Panes.** Tab and Shift-Tab ring, focus shown by border weight, scroll
   clamped at the end, a scrollbar, line numbers kept on wrapped code.
5. **Cleanup.** The solution label printed twice, the duplicate `plural`,
   the stale `C-b 5` comment, and `tui/` added to `make check-format` and
   CI.

## To confirm at milestone 2

- **Leaving a drill.** Esc keeps the sitting, and a sixth tab `6 drill`
  shows only while one is waiting. A card counting down to its return keeps
  counting.
- **Tour.** It has no keys and draws only a URL. It leaves the tab bar and
  stays reachable as `:tour`.
- **`:selectw -t N`** follows the tab bar's numbers.
- **`q`** quits on a screen and goes back inside a drill or an overlay.
- **Changing track** (today `C-a s`) gets a key of its own; `t` is free on
  every screen.

## Not in scope

- The web app's keys.
- New drill content.
- Mouse support.
- Sending widgets upstream to etui. The gaps are listed in
  `docs/tui-best-practices.md` for later.

## Tests

- `tui/test/gleamdrill_tui_test.gleam`: key flows, pressed on a model.
- `tui/test/keymap_test.gleam`: no key bound twice in a context, every help
  row resolves to its action, text fields type their keys, each model state
  maps to its context.
- From milestone 3: plain-text render snapshots at three sizes.
