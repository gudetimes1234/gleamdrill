//// The screens, by name rather than by number.
////
//// Their order and their numbers are still the web app's
//// (`gleamdrill/ui/tmux/windows`): `app.screens` reads them from there.

import gleamdrill/model as web

pub type Screen {
  Study
  Browse
  Queue
  Stats
  Tour
  Settings
  /// Only while a sitting is up.
  Drill
}

/// The screen a window's route is drawn as here.
pub fn of_route(route: web.Route) -> Result(Screen, Nil) {
  case route {
    web.StudyRoute -> Ok(Study)
    web.MenuRoute -> Ok(Browse)
    web.QueueRoute -> Ok(Queue)
    web.StatsRoute -> Ok(Stats)
    web.TourRoute -> Ok(Tour)
    web.SettingsRoute -> Ok(Settings)
    web.DrillRoute -> Ok(Drill)
    _ -> Error(Nil)
  }
}
