#!/usr/bin/env bash
# Drives the real shipment over stdin/stdout, by hand (not part of `gleam test`):
#
#   cd coachd && gleam export erlang-shipment && test/roundtrip.sh
#
# 1. A scripted session (session_started, three questions rated 8 that pass
#    on the first run, session_ended) piped in: checks the state lines and
#    the memory page.
# 2. Started again on the same folder: `get` gives the same state (replay),
#    and `history` (v1.2) a point per rated question.
# 3. kill -9 in the middle of a second concept's session, started again:
#    the same state, and the session finishes as if nothing happened.
# 4. pending.jsonl is appended on start and emptied.
#
# Everything lives in a throwaway XDG_DATA_HOME (kept with KEEP=1).
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
entry="$here/build/erlang-shipment/entrypoint.sh"
[ -x "$entry" ] || { echo "no shipment: cd coachd && gleam export erlang-shipment" >&2; exit 1; }

export XDG_DATA_HOME=$(mktemp -d "${TMPDIR:-/tmp}/coachd-roundtrip.XXXXXX")
[ "${KEEP:-0}" = 1 ] || trap 'rm -rf "$XDG_DATA_HOME"' EXIT
root="$XDG_DATA_HOME/gleamdrill"
cd /   # the shipment must work from any folder

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

ev() { # ev <concept> <n> <type> <json fields>
  printf '{"op":"append","event":{"id":"%s-s1-%s","concept":"%s","session":"s1","at":%s,"type":"%s"%s}}\n' \
    "$1" "$2" "$1" "$((1765900000000 + $2))" "$3" "${4:+,$4}"
}

question() { # question <concept> <n> <stem>
  ev "$1" "$2" question_started "\"stem\":\"$3\",\"help\":10"
  ev "$1" "$(($2 + 1))" ran "\"stem\":\"$3\",\"passed\":true,\"failing\":0,\"failing_cases\":[],\"followup\":null"
  ev "$1" "$(($2 + 2))" question_finished "\"stem\":\"$3\",\"rating\":8,\"runs_to_pass\":1,\"runs_total\":1,\"asked_hints\":0,\"auto_hints\":0,\"seconds\":41,\"skipped\":false"
}

session() { # session <concept>
  ev "$1" 1 session_started '"r":1'
  question "$1" 10 cbs01_fix_never_ends
  question "$1" 20 cbs02_finish_lower_bound
  question "$1" 30 cbs05_finish_min_rotated
  ev "$1" 40 session_ended '"fsrs_rating":3,"due_at":1766000000000'
}

final='"state":{"score":0.77,"help":4,"questions":3,"last_e":0.88,"sessions":1,"in_session":false,"session_score_start":0.0,'

# ---- 1. the scripted session
start=$(date +%s%N)
out=$(session binary-search | prlimit --core=1:1 -- "$entry" run 2>"$XDG_DATA_HOME/stderr1")
echo "$out" > "$XDG_DATA_HOME/transcript1.jsonl"
[ "$(echo "$out" | head -1)" = '{"type":"ready","protocol":1}' ] || fail "ready first"
n=$(echo "$out" | grep -c '"type":"state"')
[ "$n" = 11 ] || fail "11 state lines, got $n"
echo "$out" | tail -1 | grep -qF "$final" || fail "final state: $(echo "$out" | tail -1)"
ok "scripted session: ready, 11 state lines, U .77 help 4 ($(( ($(date +%s%N) - start) / 1000000 )) ms in all)"

page="$root/memory/binary-search.md"
grep -qF 'Score **77%** · help **4** · 1 session · 3 questions' "$page" || fail "memory page"
tail -1 "$page" | grep -qx '## My notes' || fail "empty My notes section"
ok "memory page written"

# The person's notes survive the next rewrite, byte for byte.
printf '\n- lo + (hi - lo) / 2, not (lo + hi) / 2\r\n\ttabs kept  \n' >> "$page"
notes_before=$(sed -n '/^## My notes/,$p' "$page" | od -c)

# ---- 2. replay: a new process, same folder
out=$(printf '%s\n' '{"op":"get","req":"r1","concept":"binary-search"}' \
    '{"op":"history","req":"h1","concept":"binary-search"}' '{"op":"quit"}' \
  | prlimit --core=1:1 -- "$entry" run 2>>"$XDG_DATA_HOME/stderr2")
echo "$out" | grep -F '"req":"r1"' | grep -qF "$final" || fail "replayed state: $out"
ok "replay: get after a restart gives the same state"
points='"points":[{"at":1765900000012,"score":0.44,"help":8,"questions":1},{"at":1765900000022,"score":0.66,"help":6,"questions":2},{"at":1765900000032,"score":0.77,"help":4,"questions":3}]'
echo "$out" | grep -F '"type":"history","req":"h1","concept":"binary-search"' | grep -qF "$points" \
  || fail "history: $(echo "$out" | grep h1)"
ok "history (v1.2): a point per rated question, U .44 .66 .77"

# ---- 3. kill -9 mid-session
fifo="$XDG_DATA_HOME/in"; mkfifo "$fifo"
log="$XDG_DATA_HOME/killed.jsonl"
prlimit --core=1:1 -- "$entry" run <"$fifo" >"$log" 2>>"$XDG_DATA_HOME/stderr3" &
pid=$!
exec 3>"$fifo"
{ ev linked-list 1 session_started '"r":1'; question linked-list 10 cll01; question linked-list 20 cll02; } >&3
for _ in $(seq 100); do
  grep -q '"questions":2' "$log" 2>/dev/null && break
  sleep 0.05
done
grep -q '"questions":2' "$log" || fail "second question applied before the kill"
kill -9 "$pid"; wait "$pid" 2>/dev/null || true
exec 3>&-
ok "killed with -9 after two questions"

out=$( { printf '%s\n' '{"op":"get","req":"after-kill","concept":"linked-list"}'
         question linked-list 30 cll04; ev linked-list 40 session_ended '"fsrs_rating":3,"due_at":1766000000000'
         printf '%s\n' '{"op":"get","req":"end","concept":"linked-list"}' '{"op":"quit"}'; } \
  | prlimit --core=1:1 -- "$entry" run 2>>"$XDG_DATA_HOME/stderr3")
echo "$out" | grep -F '"req":"after-kill"' | grep -qF '"score":0.66,"help":6,"questions":2' \
  || fail "state after kill: $(echo "$out" | grep after-kill)"
echo "$out" | grep -F '"req":"end"' | grep -qF "$final" || fail "finished after kill: $out"
ok "restart after kill -9: same state (U .66 help 6), the session finishes at U .77 help 4"

# Notes kept through all of that (binary-search was not rewritten since, so
# write one more event to it first).
printf '%s\n' "$(ev binary-search 50 session_started '"r":0.9')" '{"op":"quit"}' \
  | prlimit --core=1:1 -- "$entry" run >/dev/null 2>>"$XDG_DATA_HOME/stderr4"
[ "$(sed -n '/^## My notes/,$p' "$page" | od -c)" = "$notes_before" ] || fail "My notes changed"
ok "My notes kept byte for byte"

# ---- 4. pending.jsonl
pending="$root/coachd/pending.jsonl"
{ ev graphs 1 session_started '"r":1'; question graphs 10 g01; } | sed 's/^{"op":"append","event"://; s/}$//' > "$pending"
out=$(printf '%s\n' '{"op":"get","req":"p","concept":"graphs"}' '{"op":"quit"}' \
  | prlimit --core=1:1 -- "$entry" run 2>>"$XDG_DATA_HOME/stderr5")
echo "$out" | grep -F '"req":"p"' | grep -qF '"score":0.44,"help":8,"questions":1' || fail "pending: $out"
[ ! -s "$pending" ] || fail "pending.jsonl emptied"
ok "pending.jsonl appended on start and emptied"

# ---- start-up time: launch to the ready line
best=99999
for _ in 1 2 3; do
  t0=$(date +%s%N)
  printf '{"op":"quit"}\n' | "$entry" run | head -1 >/dev/null
  ms=$(( ($(date +%s%N) - t0) / 1000000 )); [ "$ms" -lt "$best" ] && best=$ms
done
ok "start-up to ready and quit: ${best} ms (best of 3)"

! grep -v '^$' "$XDG_DATA_HOME"/stderr* | grep -qi 'error' || echo "note: stderr had errors (see $XDG_DATA_HOME)"
echo "all good"
