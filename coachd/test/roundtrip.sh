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
# 5. Recurring mistakes on a concept's page, and memory/index.md lists every
#    concept, rebuilt from the logs at start-up after it is deleted.
# 6. v1.3: a live coach (a fake GLEAMDRILL_COACH_CMD speaking stream-json):
#    coach_open, two turns and their coach_reply lines, coach_close, the
#    child gone, and `entrypoint.sh run transcript` printing the question.
# 7. A judge still thinking (a child and a grandchild, both sleeping) when
#    coachd gets quit, and again at the end of stdin: nothing of it is left
#    once coachd has exited, and its folder is gone.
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
echo "$out" | head -1 | grep -q '^{"type":"ready","protocol":1,"version":"1.3","capabilities":\["history"' || fail "ready first: $(echo "$out" | head -1)"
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

# ---- 5. recurring mistakes and memory/index.md
failing() { # failing <n> <stem> <labels json>
  ev trees "$1" ran "\"stem\":\"$2\",\"passed\":false,\"failing\":1,\"failing_cases\":$3,\"followup\":null"
}
said() { # said <n> <stem> <text>
  ev trees "$1" coach_said "\"stem\":\"$2\",\"line\":4,\"text\":\"$3\""
}
{ ev trees 1 session_started '"r":1'
  failing 2 t01 '["empty tree"]'; said 3 t01 'What happens on an empty tree?'
  question trees 10 t01
  failing 20 t02 '["empty tree","one leaf"]'; said 21 t02 'Your base case misses the empty tree.'
  question trees 30 t02
  ev trees 40 session_ended '"fsrs_rating":3,"due_at":1765990000000'
} | prlimit --core=1:1 -- "$entry" run >/dev/null 2>>"$XDG_DATA_HOME/stderr6"
tpage="$root/memory/trees.md"
grep -qF -- '- **empty tree** failed in 2 runs, 2 questions: t01, t02' "$tpage" || fail "recurring mistakes: $(cat "$tpage")"
grep -qF -- '  - The coach said: "Your base case misses the empty tree."' "$tpage" || fail "coach words with their label"
ok "recurring mistakes: a label failing in two questions, with the coach's words"

index="$root/memory/index.md"
check_index() {
  [ -f "$index" ] || fail "no memory/index.md"
  for c in binary-search linked-list graphs trees; do
    grep -q "^| $c | " "$index" || fail "index lacks $c: $(cat "$index")"
  done
  # Next due first: trees (1765990000000) before the 1766000000000 ones.
  [ "$(grep '^| [a-z]' "$index" | grep -v '^| Concept' | head -1 | cut -d' ' -f2)" = trees ] || fail "index order: $(cat "$index")"
}
check_index
ok "memory/index.md lists every concept, next due first"
cp "$index" "$XDG_DATA_HOME/index-before.md"
rm "$index"
printf '{"op":"quit"}\n' | prlimit --core=1:1 -- "$entry" run >/dev/null 2>>"$XDG_DATA_HOME/stderr6"
check_index
cmp -s "$index" "$XDG_DATA_HOME/index-before.md" || fail "rebuilt index differs: $(diff "$XDG_DATA_HOME/index-before.md" "$index")"
ok "memory/index.md rebuilt from the logs at start-up, the same as before"

# ---- 6. a live coach (v1.3)
fake="$XDG_DATA_HOME/coach.sh"
cat > "$fake" <<'FAKE'
echo $$ > "$XDG_DATA_HOME/coach.pid"
n=0
while IFS= read -r line; do
  n=$((n+1))
  echo '{"type":"result","subtype":"success","is_error":false,"result":"{\"kind\":\"hint\",\"line\":'$n',\"text\":\"turn '$n'\"}"}'
done
FAKE
cfifo="$XDG_DATA_HOME/coach-in"; mkfifo "$cfifo"
clog="$XDG_DATA_HOME/coach.jsonl"
GLEAMDRILL_COACH_CMD="sh $fake" prlimit --core=1:1 -- "$entry" run <"$cfifo" >"$clog" 2>>"$XDG_DATA_HOME/stderr7" &
cpid=$!
exec 4>"$cfifo"
q='"concept":"binary-search","stem":"cbs01","session":"s9"'
printf '%s\n' "{\"op\":\"coach_open\",\"req\":\"c1\",$q,\"system\":\"be brief\"}" \
  "{\"op\":\"coach_turn\",\"req\":\"c1\",$q,\"text\":\"EVENT: asked\",\"reason\":\"asked\"}" \
  "{\"op\":\"coach_turn\",\"req\":\"c1\",$q,\"text\":\"EVENT: ran\",\"reason\":\"after_run\"}" >&4
for _ in $(seq 100); do
  [ "$(grep -c '"type":"coach_reply"' "$clog" 2>/dev/null)" = 2 ] && break
  sleep 0.05
done
head -1 "$clog" | grep -qF '"capabilities":["history","coach"]' || fail "coach capability: $(head -1 "$clog")"
grep -qF '{"type":"coach_status","req":"c1","concept":"binary-search","stem":"cbs01","status":"open","message":""}' "$clog" || fail "coach open: $(cat "$clog")"
grep '"type":"coach_reply"' "$clog" | tail -1 | grep -qF '"error":false,"line":2}' || fail "coach replies: $(cat "$clog")"
coach_pid=$(cat "$XDG_DATA_HOME/coach.pid")
printf '%s\n' "{\"op\":\"coach_close\",\"req\":\"c1\",$q}" '{"op":"quit"}' >&4
exec 4>&-
wait "$cpid"
grep -qF '"status":"closed","message":"closed"' "$clog" || fail "coach closed: $(cat "$clog")"
! ps -o stat= -p "$coach_pid" 2>/dev/null | grep -qv Z || fail "the coach's process still runs"
ok "live coach: open, two turns answered (line 1, 2), closed, its process gone"
list=$("$entry" run transcript 2>>"$XDG_DATA_HOME/stderr7")
[ "$list" = "binary-search/cbs01/s9" ] || fail "transcript list: $list"
text=$("$entry" run transcript binary-search/cbs01/s9 2>>"$XDG_DATA_HOME/stderr7")
for want in "opened c1 (shell)" "turn c1 (asked)" "    EVENT: ran" "reply c1 in" "closed c1: closed"; do
  echo "$text" | grep -qF -- "$want" || fail "transcript lacks '$want': $text"
done
ok "coachd transcript replays the question from its log ($(echo "$text" | grep -c '^+') entries)"

# ---- 7. a judge still running when coachd stops: nothing survives it
judge="$XDG_DATA_HOME/judge.sh"
cat > "$judge" <<'JUDGE'
cat > /dev/null
sh -c "sleep $MARK.2" &
sleep "$MARK.1"
JUDGE
offer='{"op":"offer_followup","req":"j1","concept":"graphs","stem":"g1","eligible":["log-n"],"code":"x","variants":[],"help":6,"score":0.5}'
jtmp="$XDG_DATA_HOME/judge-tmp"; mkdir -p "$jtmp"
for ending in quit eof; do
  mark="4$(date +%N | cut -c1-6)"
  jfifo="$XDG_DATA_HOME/judge-in-$ending"; mkfifo "$jfifo"
  MARK=$mark TMPDIR=$jtmp GLEAMDRILL_JUDGE_CMD="sh $judge" GLEAMDRILL_COACH=0 \
    prlimit --core=1:1 -- "$entry" run <"$jfifo" >"$XDG_DATA_HOME/judge-$ending.jsonl" 2>>"$XDG_DATA_HOME/stderr8" &
  jpid=$!
  exec 5>"$jfifo"
  echo "$offer" >&5
  for _ in $(seq 100); do
    [ "$(pgrep -fc "^sleep $mark" || true)" = 2 ] && break
    sleep 0.05
  done
  [ "$(pgrep -fc "^sleep $mark" || true)" = 2 ] || fail "the fake judge ($ending) never started its two sleeps"
  [ $ending = quit ] && echo '{"op":"quit"}' >&5
  exec 5>&-
  wait "$jpid"
  left=$(pgrep -fa "^sleep $mark" || true)
  [ -z "$left" ] || { pkill -9 -f "^sleep $mark" || true; fail "the judge outlived coachd ($ending): $left"; }
  ! grep -q '"req":"j1"' "$XDG_DATA_HOME/judge-$ending.jsonl" || fail "a reply for a stopped judge ($ending)"
done
[ -z "$(ls -A "$jtmp")" ] || fail "the judge's folder is left: $(ls -A "$jtmp")"
ok "a judge thinking at quit and at EOF: its child and grandchild gone when coachd exits, its folder too"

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
