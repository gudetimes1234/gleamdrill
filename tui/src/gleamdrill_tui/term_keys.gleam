//// A key as etui names it (`"j"`, `"ctrl+w"`, `"alt+x"`, `"shift+up"`,
//// `"f5"`), back into the bytes a terminal sends for it, for the editor in
//// the code pane.
////
//// etui parses the terminal's input into names before the app sees it, so
//// the bytes are spelled again here the way xterm spells them. Arrows go out
//// in normal cursor-key mode; `pty.send_key` switches them to application
//// mode when the program has asked for that.

import gleam/int
import gleam/string

const esc = "\u{001B}"

/// The bytes for `key`, or "" for a name with no bytes.
pub fn encode(key: String) -> String {
  case string.length(key) {
    // A character, any character: typed as it is. etui hands Ctrl-A..Ctrl-Z
    // over as names, and the other control bytes (Ctrl-\, Ctrl-]) as
    // themselves.
    1 -> key
    _ -> named(key)
  }
}

fn named(key: String) -> String {
  case key {
    "enter" -> "\r"
    "tab" -> "\t"
    "backtab" | "shift+tab" -> esc <> "[Z"
    "backspace" -> "\u{007F}"
    "esc" -> esc
    "space" -> " "
    _ ->
      case special(key, 1) {
        Ok(bytes) -> bytes
        Error(Nil) -> modified(key)
      }
  }
}

/// `ctrl+`, `alt+` and `shift+` in front of a key.
fn modified(key: String) -> String {
  let #(ctrl, rest) = strip(key, "ctrl+")
  let #(alt, rest) = strip(rest, "alt+")
  let #(shift, rest) = strip(rest, "shift+")
  let bits =
    1
    + case shift {
      True -> 1
      False -> 0
    }
    + case alt {
      True -> 2
      False -> 0
    }
    + case ctrl {
      True -> 4
      False -> 0
    }
  case special(rest, bits) {
    // An arrow, a function key and the like: xterm puts the modifiers in.
    Ok(bytes) if bits > 1 -> bytes
    _ ->
      case ctrl, alt, shift {
        True, False, False -> control(rest)
        False, True, False -> esc <> encode(rest)
        True, True, False -> esc <> control(rest)
        False, False, True -> string.uppercase(rest)
        _, _, _ -> ""
      }
  }
}

fn strip(key: String, prefix: String) -> #(Bool, String) {
  case string.starts_with(key, prefix) && key != prefix {
    True -> #(True, string.drop_start(key, string.length(prefix)))
    False -> #(False, key)
  }
}

/// Ctrl with a letter or one of the punctuation keys that have a control
/// byte; "" for one that hasn't.
fn control(key: String) -> String {
  case string.to_utf_codepoints(string.lowercase(key)) {
    [cp] -> {
      let n = string.utf_codepoint_to_int(cp)
      case n {
        _ if n >= 0x61 && n <= 0x7A -> char(n - 0x60)
        // @ [ \ ] ^ _
        0x40 | 0x20 | 0x32 -> char(0)
        _ if n >= 0x5B && n <= 0x5F -> char(n - 0x40)
        0x3F -> "\u{007F}"
        _ -> ""
      }
    }
    _ ->
      case key {
        "space" -> char(0)
        _ -> ""
      }
  }
}

fn char(n: Int) -> String {
  case string.utf_codepoint(n) {
    Ok(cp) -> string.from_utf_codepoints([cp])
    Error(Nil) -> ""
  }
}

/// The keys with escape sequences, with `bits` xterm's modifier parameter
/// (1 = none, 2 shift, 3 alt, 5 ctrl, and their sums).
fn special(key: String, bits: Int) -> Result(String, Nil) {
  let letter = fn(final: String) {
    case bits {
      1 -> esc <> "[" <> final
      _ -> esc <> "[1;" <> int.to_string(bits) <> final
    }
  }
  let ss3 = fn(final: String) {
    case bits {
      1 -> esc <> "O" <> final
      _ -> esc <> "[1;" <> int.to_string(bits) <> final
    }
  }
  let tilde = fn(n: Int) {
    case bits {
      1 -> esc <> "[" <> int.to_string(n) <> "~"
      _ -> esc <> "[" <> int.to_string(n) <> ";" <> int.to_string(bits) <> "~"
    }
  }
  case key {
    "up" -> Ok(letter("A"))
    "down" -> Ok(letter("B"))
    "right" -> Ok(letter("C"))
    "left" -> Ok(letter("D"))
    "home" -> Ok(letter("H"))
    "end" -> Ok(letter("F"))
    "insert" -> Ok(tilde(2))
    "delete" -> Ok(tilde(3))
    "pageup" -> Ok(tilde(5))
    "pagedown" -> Ok(tilde(6))
    "f1" -> Ok(ss3("P"))
    "f2" -> Ok(ss3("Q"))
    "f3" -> Ok(ss3("R"))
    "f4" -> Ok(ss3("S"))
    "f5" -> Ok(tilde(15))
    "f6" -> Ok(tilde(17))
    "f7" -> Ok(tilde(18))
    "f8" -> Ok(tilde(19))
    "f9" -> Ok(tilde(20))
    "f10" -> Ok(tilde(21))
    "f11" -> Ok(tilde(23))
    "f12" -> Ok(tilde(24))
    _ -> Error(Nil)
  }
}
