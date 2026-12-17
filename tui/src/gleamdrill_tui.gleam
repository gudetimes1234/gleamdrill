//// GleamDrill in the terminal: the web app's catalogue, scheduler and tmux
//// keys, drawn with etui and run by Node, on the desktop or in Termux.
////
//// `gleam run` from this directory, in a real terminal. Guest progress is
//// kept in `$XDG_DATA_HOME/gleamdrill/guest.json`; sign in from settings
//// (`C-b 5`) to study the account the web app uses.

import etui/geometry
import gleam/javascript/promise.{type Promise}
import gleamdrill_tui/app
import gleamdrill_tui/runtime
import gleamdrill_tui/sys
import gleamdrill_tui/view

pub fn main() -> Promise(Nil) {
  runtime.run(runtime.Game(
    load: app.load,
    keypressed: fn(m, key) { in_range(app.keypressed(m, key)) },
    pasted: app.pasted,
    received: app.received,
    update: app.update,
    draw: view.draw,
    quit: app.quit,
    animating: app.animating,
    live: app.live,
    refresh: app.refresh_ms,
  ))
}

/// A key's step with the scrolls it moved kept in range for the terminal's
/// size now, so a pane scrolled past its end comes straight back.
fn in_range(
  step: #(app.Model, List(runtime.Effect(app.Msg))),
) -> #(app.Model, List(runtime.Effect(app.Msg))) {
  let #(cols, rows) = sys.window_size()
  #(view.clamp_scroll(step.0, geometry.rect_new(0, 0, cols, rows)), step.1)
}
