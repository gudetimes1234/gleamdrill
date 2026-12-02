#!/usr/bin/env bash
#
# End-to-end API smoke test. Exercises the real HTTP surface against a running
# server and a real database -- the things gleeunit cannot reach: status codes,
# JSON shapes, CORS, and the auth boundary.
#
#   make server-smoke          (starts nothing; expects a server on $BASE)
#   BASE=https://... test/smoke.sh
#
set -u
B="${BASE:-http://127.0.0.1:1637}"
pass=0
fail=0

check() {
  if [ "$2" = "$3" ]; then
    pass=$((pass + 1)); printf '  ok   %s\n' "$1"
  else
    fail=$((fail + 1)); printf '  FAIL %s: expected %s got %s\n' "$1" "$2" "$3"
  fi
}

# Subscript expressions are relative to the document; anything else is a full
# expression with `d` in scope.
j() { python3 -c "
import sys, json
d = json.load(sys.stdin)
e = sys.argv[1]
print(eval(('d' + e) if e.startswith('[') else e))
" "$1"; }

status() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

CT="content-type: application/json"
PW="correct-horse-battery"
EMAIL="smoke-$RANDOM$RANDOM@example.com"
# The Python catalogue's category is the bare name; only the other four carry
# a suffix. This used to say "NeetCode 150 · Python", a category the catalogue
# has never had -- the server validates nothing about the string, so it was
# cards under a name nothing could reach, and under tracks a phantom track.
REF='"category":"NeetCode 150","subcategory":"Arrays & Hashing","title":"Contains Duplicate"'
# A ref in a *second* track, for everything that has to prove one track
# cannot reach into another. Its own name: `REF2` is reassigned further down.
GOREF='"category":"NeetCode 150 (Go)","subcategory":"Arrays & Hashing","title":"Two Sum"'

echo "== accounts ($EMAIL)"
BODY=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$EMAIL\",\"password\":\"$PW\"}")
TOKEN=$(echo "$BODY" | j "['token']")
AUTH="authorization: Bearer $TOKEN"
[ -n "$TOKEN" ] && { pass=$((pass+1)); echo "  ok   signup returns a token"; } \
                || { fail=$((fail+1)); echo "  FAIL signup returned no token"; }
check "duplicate signup is 409" 409 "$(status -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$EMAIL\",\"password\":\"$PW\"}")"
check "short password is 422" 422 "$(status -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"s-$RANDOM@example.com\",\"password\":\"tiny\"}")"
check "malformed email is 422" 422 "$(status -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"nope\",\"password\":\"$PW\"}")"
check "me with token is 200" 200 "$(status "$B/api/me" -H "$AUTH")"
check "me without token is 401" 401 "$(status "$B/api/me")"
check "me with a bad token is 401" 401 "$(status "$B/api/me" -H "authorization: Bearer nonsense")"
check "me without the Bearer scheme is 401" 401 "$(status "$B/api/me" -H "authorization: $TOKEN")"
check "login is 200" 200 "$(status -X POST "$B/api/auth/login" -H "$CT" -d "{\"email\":\"$EMAIL\",\"password\":\"$PW\"}")"
check "login is case-insensitive on email" 200 "$(status -X POST "$B/api/auth/login" -H "$CT" -d "{\"email\":\"${EMAIL^^}\",\"password\":\"$PW\"}")"
check "wrong password is 401" 401 "$(status -X POST "$B/api/auth/login" -H "$CT" -d "{\"email\":\"$EMAIL\",\"password\":\"wrong-password-xx\"}")"
# An unknown account must be indistinguishable from a wrong password, or the
# API becomes an account-enumeration oracle.
check "unknown account is 401, not 404" 401 "$(status -X POST "$B/api/auth/login" -H "$CT" -d "{\"email\":\"ghost-$RANDOM@example.com\",\"password\":\"$PW\"}")"

echo "== boot state"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "starts with no cards" 0 "$(echo "$S" | j "len(d['cards'])")"
check "ships 21 FSRS parameters" 21 "$(echo "$S" | j "len(d['settings']['parameters'])")"
# A new account must start on the same numbers the app and guest mode use.
# These lived twice -- once in wire.default_settings and once as column
# defaults in migration 1 -- and drifted the moment one of them changed, so a
# guest studying 5 new a day silently got 10 on signing up.
check "a new account starts on the documented new-card limit" 5 \
  "$(echo "$S" | j "['settings']['newPerDay']")"
check "and the documented review limit" 100 \
  "$(echo "$S" | j "['settings']['reviewsPerDay']")"
check "and the documented rollover hour" 4 \
  "$(echo "$S" | j "['settings']['dayStartHour']")"
check "and the documented retention target" 0.9 \
  "$(echo "$S" | j "['settings']['desiredRetention']")"
check "the day's new-card budget matches the limit" 5 \
  "$(echo "$S" | j "['today']['newRemaining']")"
check "nothing is due" 0 "$(echo "$S" | j "['today']['dueNow']")"

echo "== scheduling"
R=$(curl -s -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":3,\"durationMs\":42000}")
check "a new card enters learning" 1 "$(echo "$R" | j "['card']['state']")"
check "reps is 1" 1 "$(echo "$R" | j "['card']['reps']")"
check "stability seeds from w2" 2.3065 "$(echo "$R" | j "['card']['stability']")"
check "the review is counted today" 1 "$(echo "$R" | j "['today']['reviewsDone']")"
check "the card counts as introduced" 1 "$(echo "$R" | j "['today']['newIntroduced']")"
check "second learning step is 10 minutes out" 600 \
  "$(python3 -c "print(round($(echo "$R" | j "['card']['due']") - $(echo "$R" | j "['now']")))")"

R=$(curl -s -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":3}")
check "clearing the last step graduates the card" 2 "$(echo "$R" | j "['card']['state']")"
check "step is cleared on graduation" None "$(echo "$R" | j "['card']['step']")"

echo "== the grade is the user's own, server-side too"
R=$(curl -s -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":4,\"autoFailed\":true}")
check "a failed harness keeps the rating 4" 2 "$(echo "$R" | j "['card']['state']")"
check "no lapse is counted" 0 "$(echo "$R" | j "['card']['lapses']")"
R=$(curl -s -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":4,\"revealed\":true}")
check "a revealed solution keeps the rating too" 2 "$(echo "$R" | j "['card']['state']")"
check "a rating outside 1-4 is 422" 422 "$(status -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":9}")"
check "reviewing without a token is 401" 401 "$(status -X POST "$B/api/reviews" -H "$CT" -d "{$REF,\"rating\":3}")"

echo "== practice sittings grade freely"
PE="practice-$RANDOM$RANDOM@example.com"
PT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$PE\",\"password\":\"$PW\"}" | j "['token']")
PA="authorization: Bearer $PT"
R=$(curl -s -X POST "$B/api/reviews" -H "$PA" -H "$CT" -d "{$REF,\"rating\":3}")
check "the practice account's first review lands" 1 "$(echo "$R" | j "['card']['state']")"
R=$(curl -s -X POST "$B/api/reviews" -H "$PA" -H "$CT" -d "{$REF,\"rating\":4,\"autoFailed\":true,\"practice\":true}")
check "practice keeps its rating despite a failed harness" 2 "$(echo "$R" | j "['card']['state']")"
R=$(curl -s -X POST "$B/api/reviews" -H "$PA" -H "$CT" -d "{$REF,\"rating\":4,\"revealed\":true,\"practice\":true}")
check "practice keeps its rating despite a reveal" 2 "$(echo "$R" | j "['card']['state']")"
R=$(curl -s -X POST "$B/api/reviews" -H "$PA" -H "$CT" -d "{$REF,\"rating\":4,\"autoFailed\":true}")
check "without the flag the rating still stands" 2 "$(echo "$R" | j "['card']['state']")"

echo "== the first encounter grades freely"
FE="first-$RANDOM$RANDOM@example.com"
FET=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$FE\",\"password\":\"$PW\"}" | j "['token']")
FA="authorization: Bearer $FET"
# Revealing the solution on the very first review is the learning step: the
# self-grade stands, and the log still records revealed=true.
R=$(curl -s -X POST "$B/api/reviews" -H "$FA" -H "$CT" -d "{$REF,\"rating\":3,\"revealed\":true}")
check "a revealed first review keeps its grade" 2.3065 "$(echo "$R" | j "['card']['stability']")"
check "and schedules as Good, not Again" 1 "$(echo "$R" | j "['card']['state']")"
# Second review: an Easy with the solution revealed still graduates the card.
# The reveal is on the log row, not in the schedule.
R=$(curl -s -X POST "$B/api/reviews" -H "$FA" -H "$CT" -d "{$REF,\"rating\":4,\"revealed\":true}")
check "a later revealed review keeps its grade" 2 "$(echo "$R" | j "['card']['state']")"
check "and graduates" None "$(echo "$R" | j "['card']['step']")"

echo "== suspend"
R=$(curl -s -X PATCH "$B/api/cards" -H "$AUTH" -H "$CT" -d "{$REF,\"suspended\":true}")
check "a card can be parked" True "$(echo "$R" | j "['card']['suspended']")"
check "a parked card leaves the due count" 0 "$(echo "$R" | j "['today']['dueNow']")"
R=$(curl -s -X PATCH "$B/api/cards" -H "$AUTH" -H "$CT" -d "{$REF,\"suspended\":false}")
check "and can be resumed" False "$(echo "$R" | j "['card']['suspended']")"
check "an unseen problem has no card to park" 404 "$(status -X PATCH "$B/api/cards" -H "$AUTH" -H "$CT" -d "{\"category\":\"NeetCode 150\",\"subcategory\":\"Nope\",\"title\":\"Nope\",\"suspended\":true}")"
check "parking without a token is 401" 401 "$(status -X PATCH "$B/api/cards" -H "$CT" -d "{$REF,\"suspended\":true}")"
check "a body without the flag is 422" 422 "$(status -X PATCH "$B/api/cards" -H "$AUTH" -H "$CT" -d "{$REF}")"

echo "== the study queue"
QE="queue-$RANDOM$RANDOM@example.com"
QT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$QE\",\"password\":\"$PW\"}" | j "['token']")
QA="authorization: Bearer $QT"
REF2='"category":"NeetCode 150","subcategory":"Arrays & Hashing","title":"Valid Anagram"'
Q=$(curl -s -X POST "$B/api/cards" -H "$QA" -H "$CT" -d "{\"problems\":[{$REF},{$REF2}]}")
check "queueing answers with both cards" 2 "$(echo "$Q" | j "len(d['cards'])")"
check "a queued card starts unreviewed" 0 "$(echo "$Q" | j "['cards'][0]['reps']")"
# The whole point of leaving introducedAt null: queueing must not spend the
# daily new budget on problems that have not been opened.
check "queueing does not introduce anything" 0 "$(echo "$Q" | j "['today']['newIntroduced']")"
check "and the new budget is untouched" 5 "$(echo "$Q" | j "['today']['newRemaining']")"
# A queued card is due immediately by date. Counting it as a review would
# report the whole New pile as a backlog.
check "a queued card is not counted as due" 0 "$(echo "$Q" | j "['today']['dueNow']")"
Q=$(curl -s -X POST "$B/api/cards" -H "$QA" -H "$CT" -d "{\"problems\":[{$REF}]}")
check "queueing again is idempotent" 1 "$(echo "$Q" | j "len(d['cards'])")"
S=$(curl -s "$B/api/state" -H "$QA")
check "state holds the two queued cards" 2 "$(echo "$S" | j "len(d['cards'])")"

Q=$(curl -s -X DELETE "$B/api/cards" -H "$QA" -H "$CT" -d "{\"problems\":[{$REF2}]}")
check "an unstudied card leaves the queue" 1 "$(echo "$Q" | j "len(d['removed'])")"
check "and nothing is refused" 0 "$(echo "$Q" | j "len(d['refused'])")"
S=$(curl -s "$B/api/state" -H "$QA")
check "state is down to one card" 1 "$(echo "$S" | j "len(d['cards'])")"

# The safety rule: reviews cascade on delete, so a studied card is refused
# rather than taking its log with it.
curl -s -o /dev/null -X POST "$B/api/reviews" -H "$QA" -H "$CT" -d "{$REF,\"rating\":3}"
Q=$(curl -s -X DELETE "$B/api/cards" -H "$QA" -H "$CT" -d "{\"problems\":[{$REF}]}")
check "a studied card is refused, not deleted" 1 "$(echo "$Q" | j "len(d['refused'])")"
check "and stays removed from nothing" 0 "$(echo "$Q" | j "len(d['removed'])")"
S=$(curl -s "$B/api/state" -H "$QA")
check "the studied card is still there" 1 "$(echo "$S" | j "len(d['cards'])")"
check "and the first review stamped introducedAt" 1 "$(echo "$S" | j "['today']['newIntroduced']")"

check "queueing without a token is 401" 401 "$(status -X POST "$B/api/cards" -H "$CT" -d "{\"problems\":[{$REF}]}")"
check "dequeueing without a token is 401" 401 "$(status -X DELETE "$B/api/cards" -H "$CT" -d "{\"problems\":[{$REF}]}")"
check "a body with no problems key is 422" 422 "$(status -X POST "$B/api/cards" -H "$QA" -H "$CT" -d "{$REF}")"
check "an empty problem list is 422" 422 "$(status -X POST "$B/api/cards" -H "$QA" -H "$CT" -d "{\"problems\":[]}")"

echo "== drafts"
check "a draft saves" 204 "$(status -X PUT "$B/api/drafts" -H "$AUTH" -H "$CT" -d "{$REF,\"body\":\"def f(): pass\"}")"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "the draft round-trips" "def f(): pass" "$(echo "$S" | j "['drafts'][0]['body']")"
check "state now holds one card" 1 "$(echo "$S" | j "len(d['cards'])")"
# A graded problem starts from the stub next time: the review takes the
# draft with it, in the same transaction. On its own account, so the
# review counts the rest of this script asserts are not disturbed.
DT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"drafts-$RANDOM@example.com\",\"password\":\"$PW\"}" | j "['token']")
DA="authorization: Bearer $DT"
curl -s -o /dev/null -X PUT "$B/api/drafts" -H "$DA" -H "$CT" -d "{$REF,\"body\":\"def f(): pass\"}"
curl -s -o /dev/null -X POST "$B/api/reviews" -H "$DA" -H "$CT" -d "{$REF,\"rating\":3,\"durationMs\":1000}"
S=$(curl -s "$B/api/state" -H "$DA")
check "a review deletes the problem's draft" 0 "$(echo "$S" | j "len(d['drafts'])")"
check "a draft saves again after the review" 204 "$(status -X PUT "$B/api/drafts" -H "$DA" -H "$CT" -d "{$REF,\"body\":\"half done\"}")"
check "a draft can be dropped without a review" 204 "$(status -X DELETE "$B/api/drafts" -H "$DA" -H "$CT" -d "{$REF}")"
S=$(curl -s "$B/api/state" -H "$DA")
check "and it is gone" 0 "$(echo "$S" | j "len(d['drafts'])")"
check "dropping a draft without a token is 401" 401 "$(status -X DELETE "$B/api/drafts" -H "$CT" -d "{$REF}")"

echo "== notes"
check "a note saves" 204 "$(status -X PUT "$B/api/notes" -H "$AUTH" -H "$CT" -d "{$REF,\"body\":\"forgot the empty list\"}")"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "the note round-trips" "forgot the empty list" "$(echo "$S" | j "['notes'][0]['body']")"
check "a note edits in place" 204 "$(status -X PUT "$B/api/notes" -H "$AUTH" -H "$CT" -d "{$REF,\"body\":\"use a set\"}")"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "and there is still one" 1 "$(echo "$S" | j "len(d['notes'])")"
check "with the new body" "use a set" "$(echo "$S" | j "['notes'][0]['body']")"
check "a blank note clears it" 204 "$(status -X PUT "$B/api/notes" -H "$AUTH" -H "$CT" -d "{$REF,\"body\":\"  \"}")"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "and it is gone" 0 "$(echo "$S" | j "len(d['notes'])")"
check "a note needs a body" 422 "$(status -X PUT "$B/api/notes" -H "$AUTH" -H "$CT" -d "{$REF}")"

echo "== undo"
# One more review, then take it back: the card, the day's count and the log
# all return to exactly what they were.
S=$(curl -s "$B/api/state" -H "$AUTH")
REPS_BEFORE=$(echo "$S" | j "next(c['reps'] for c in d['cards'] if c['title'] == 'Contains Duplicate')")
STAB_BEFORE=$(echo "$S" | j "next(c['stability'] for c in d['cards'] if c['title'] == 'Contains Duplicate')")
DONE_BEFORE=$(echo "$S" | j "['today']['reviewsDone']")
check "a review to undo" 200 "$(status -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":1}")"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "which moved the card" "$((REPS_BEFORE + 1))" "$(echo "$S" | j "next(c['reps'] for c in d['cards'] if c['title'] == 'Contains Duplicate')")"
U=$(curl -s -X DELETE "$B/api/reviews" -H "$AUTH")
check "undo returns the restored card" "$REPS_BEFORE" "$(echo "$U" | j "['card']['reps']")"
check "with its stability back" "$STAB_BEFORE" "$(echo "$U" | j "['card']['stability']")"
check "and the day's count back" "$DONE_BEFORE" "$(echo "$U" | j "['today']['reviewsDone']")"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "the state agrees" "$REPS_BEFORE" "$(echo "$S" | j "next(c['reps'] for c in d['cards'] if c['title'] == 'Contains Duplicate')")"
H=$(curl -s "$B/api/history?category=NeetCode%20150&subcategory=Arrays%20%26%20Hashing&title=Contains%20Duplicate" -H "$AUTH")
check "and the log has forgotten the review" 4 "$(echo "$H" | j "len(d['reviews'])")"
# A review that created its card: undoing it takes the card out again.
NEWREF='"category":"NeetCode 150","subcategory":"Arrays & Hashing","title":"Two Sum"'
check "a first review on a new problem" 200 "$(status -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$NEWREF,\"rating\":3}")"
check "made a card" 2 "$(curl -s "$B/api/state" -H "$AUTH" | j "len(d['cards'])")"
U=$(curl -s -X DELETE "$B/api/reviews" -H "$AUTH")
check "undoing it returns no card" None "$(echo "$U" | j "['card']")"
check "and the card is gone" 1 "$(curl -s "$B/api/state" -H "$AUTH" | j "len(d['cards'])")"
T3=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"undo-$RANDOM$RANDOM@example.com\",\"password\":\"$PW\"}" | j "['token']")
check "nothing to undo is 409" 409 "$(status -X DELETE "$B/api/reviews" -H "authorization: Bearer $T3")"

echo "== settings"
SET=$(curl -s "$B/api/settings" -H "$AUTH" | python3 -c "import sys,json;print(json.dumps(json.load(sys.stdin)['settings']))")
mutate() { echo "$SET" | python3 -c "import sys,json;d=json.load(sys.stdin);d.update(json.loads(sys.argv[1]));print(json.dumps(d))" "$1"; }
check "retention below 0.7 is rejected" 422 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$(mutate '{"desiredRetention":0.5}')")"
check "an unknown timezone is rejected" 422 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$(mutate '{"timezone":"Mars/Olympus"}')")"
check "a short parameter list is rejected" 422 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$(mutate '{"parameters":[1.0,2.0]}')")"
check "a zero-minute learning step is rejected" 422 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$(mutate '{"learningSteps":[0,10]}')")"
check "a reminder hour out of range is rejected" 422 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$(mutate '{"reminderHour":24}')")"
check "a reminder hour is accepted" 200 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$(mutate '{"reminderHour":8}')")"
check "and comes back" 8 "$(curl -s "$B/api/settings" -H "$AUTH" | j "['settings']['reminderHour']")"
check "settings without the field leave it off" 200 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$SET")"
check "so it reads as null" None "$(curl -s "$B/api/settings" -H "$AUTH" | j "['settings']['reminderHour']")"
check "valid settings are accepted" 200 "$(status -X PUT "$B/api/settings" -H "$AUTH" -H "$CT" -d "$(mutate '{"newPerDay":25,"timezone":"America/New_York"}')")"
S=$(curl -s "$B/api/state" -H "$AUTH")
check "the new limit takes effect" 24 "$(echo "$S" | j "['today']['newRemaining']")"
check "the timezone persists" "America/New_York" "$(echo "$S" | j "['settings']['timezone']")"

echo "== stats"
T=$(curl -s "$B/api/stats" -H "$AUTH")
check "every review is counted" 4 "$(echo "$T" | j "['totalReviews']")"
# Reviews 1 and 2 were the learning steps; reviews 3 and 4 began from the
# Review state and were both graded Easy, so true retention is 2 of 2.
check "mature reviews exclude learning" 2 "$(echo "$T" | j "['matureReviews']")"
check "the grades pressed count toward retention" 2 "$(echo "$T" | j "['matureCorrect']")"
check "a study day today makes a streak of 1" 1 "$(echo "$T" | j "['streakDays']")"
check "today appears in the history" 4 "$(echo "$T" | j "next(h['total'] for h in d['history'] if h['daysAgo'] == 0)")"
check "the card appears in the forecast" 1 "$(echo "$T" | j "sum(f['count'] for f in d['forecast'])")"

echo "== timezone is taken from the client at signup"
TZE="tz-$RANDOM$RANDOM@example.com"
TZT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" \
  -d "{\"email\":\"$TZE\",\"password\":\"$PW\",\"timezone\":\"America/New_York\"}" | j "['token']")
check "the browser's zone is stored" "America/New_York" \
  "$(curl -s "$B/api/state" -H "authorization: Bearer $TZT" | j "['settings']['timezone']")"
# Study days roll over at 04:00 LOCAL. Without this the boundary would land at
# 04:00 UTC for everyone, which is around midnight in the US.
check "the day boundary follows that zone" True \
  "$(curl -s "$B/api/state" -H "authorization: Bearer $TZT" | python3 -c "
import sys, json, datetime, zoneinfo
d = json.load(sys.stdin)
start = datetime.datetime.fromtimestamp(d['today']['dayStart'], zoneinfo.ZoneInfo('America/New_York'))
print(start.hour == d['settings']['dayStartHour'])
")"
BADTZ=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" \
  -d "{\"email\":\"badtz-$RANDOM@example.com\",\"password\":\"$PW\",\"timezone\":\"Mars/Olympus\"}" | j "['token']")
check "a bogus zone falls back to UTC rather than failing signup" "UTC" \
  "$(curl -s "$B/api/state" -H "authorization: Bearer $BADTZ" | j "['settings']['timezone']")"
check "omitting the zone still works" 200 \
  "$(status -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"notz-$RANDOM@example.com\",\"password\":\"$PW\"}")"

echo "== guest upgrade: cards arrive with the scheduling they earned"
GE="guest-$RANDOM$RANDOM@example.com"
GT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$GE\",\"password\":\"$PW\"}" | j "['token']")
GA="authorization: Bearer $GT"
# A card a guest drilled to maturity: 40 days of stability, due in 40 days.
DUE=$(python3 -c "import time; print(time.time() + 40*86400)")
LAST=$(python3 -c "import time; print(time.time() - 86400)")
GCARD="{$REF,\"state\":2,\"step\":null,\"stability\":40.5,\"difficulty\":5.25,\"due\":$DUE,\"lastReview\":$LAST,\"reps\":7,\"lapses\":2,\"introducedAt\":$LAST}"
check "guest cards import" 204 \
  "$(status -X POST "$B/api/import" -H "$GA" -H "$CT" -d "{\"cards\":[$GCARD],\"drafts\":[],\"solved\":[]}")"
GS=$(curl -s "$B/api/state" -H "$GA")
check "stability is preserved, not reseeded" 40.5 "$(echo "$GS" | j "['cards'][0]['stability']")"
check "difficulty is preserved" 5.25 "$(echo "$GS" | j "['cards'][0]['difficulty']")"
check "reps are preserved" 7 "$(echo "$GS" | j "['cards'][0]['reps']")"
check "lapses are preserved" 2 "$(echo "$GS" | j "['cards'][0]['lapses']")"
check "the card is in review state" 2 "$(echo "$GS" | j "['cards'][0]['state']")"
check "it is not due today" 0 "$(echo "$GS" | j "['today']['dueNow']")"
# Card state carries over; the review log deliberately does not.
check "no reviews are fabricated from imported cards" 0 \
  "$(curl -s "$B/api/stats" -H "$GA" | j "['totalReviews']")"
check "introducedAt crosses the wire" True \
  "$(echo "$GS" | j "d['cards'][0]['introducedAt'] is not None")"
# A guest can upgrade with a queue of problems they have never opened. Those
# carry a null stamp, and it has to stay null: stamping them on arrival would
# spend the whole daily new budget the moment the account was created, and the
# new account would report nothing new to study on day one.
QGE="queued-guest-$RANDOM$RANDOM@example.com"
QGT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$QGE\",\"password\":\"$PW\"}" | j "['token']")
QGA="authorization: Bearer $QGT"
UNSEEN="{$REF,\"state\":1,\"step\":0,\"stability\":null,\"difficulty\":null,\"due\":$LAST,\"lastReview\":null,\"reps\":0,\"lapses\":0,\"introducedAt\":null}"
curl -s -o /dev/null -X POST "$B/api/import" -H "$QGA" -H "$CT" -d "{\"cards\":[$UNSEEN],\"drafts\":[],\"solved\":[]}"
QGS=$(curl -s "$B/api/state" -H "$QGA")
check "an unopened queued card imports unstamped" True \
  "$(echo "$QGS" | j "d['cards'][0]['introducedAt'] is None")"
check "and costs nothing against the new budget" 5 \
  "$(echo "$QGS" | j "['today']['newRemaining']")"
check "and is not counted as due either" 0 "$(echo "$QGS" | j "['today']['dueNow']")"
# A second import must not clobber the real scheduling already there.
STALE="{$REF,\"state\":1,\"step\":0,\"stability\":1.0,\"difficulty\":9.0,\"due\":$DUE,\"lastReview\":null,\"reps\":0,\"lapses\":0}"
curl -s -X POST "$B/api/import" -H "$GA" -H "$CT" -d "{\"cards\":[$STALE],\"drafts\":[],\"solved\":[]}" > /dev/null
check "re-importing cannot overwrite existing scheduling" 40.5 \
  "$(curl -s "$B/api/state" -H "$GA" | j "['cards'][0]['stability']")"

echo "== one-time legacy import"
IMP="{\"solved\":[{$REF}],\"drafts\":[{$REF,\"body\":\"imported draft\"}]}"
T3TOK=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"legacy-$RANDOM$RANDOM@example.com\",\"password\":\"$PW\"}" | j "['token']")
A3="authorization: Bearer $T3TOK"
check "import accepted" 204 "$(status -X POST "$B/api/import" -H "$A3" -H "$CT" -d "$IMP")"
S=$(curl -s "$B/api/state" -H "$A3")
check "a solved problem became a card" 1 "$(echo "$S" | j "len(d['cards'])")"
check "seeded straight into review state" 2 "$(echo "$S" | j "['cards'][0]['state']")"
check "seeded from a Good first answer" 2.3065 "$(echo "$S" | j "['cards'][0]['stability']")"
check "the draft came across" "imported draft" "$(echo "$S" | j "['drafts'][0]['body']")"
# Seeding must never invent review history -- that is what the optimizer would
# later be trained on.
check "no reviews were fabricated" 0 "$(curl -s "$B/api/stats" -H "$A3" | j "['totalReviews']")"
check "re-importing is harmless" 204 "$(status -X POST "$B/api/import" -H "$A3" -H "$CT" -d "$IMP")"
check "and does not duplicate the card" 1 "$(curl -s "$B/api/state" -H "$A3" | j "len(d['cards'])")"

echo "== insights and history"
# The main account so far: Good(42s, clean), Good(untimed, clean),
# autoFailed(4), revealed(4). Insights must count only the timed clean solve,
# and the history must keep the truth of every row.
I=$(curl -s "$B/api/insights" -H "$AUTH")
check "one timed clean solve" 1 "$(echo "$I" | j "len(d['cleanSolves'])")"
check "with its real duration" 42000 "$(echo "$I" | j "['cleanSolves'][0]['durationMs']")"
check "the reveal is counted" 1 "$(echo "$I" | j "['reveals'][0]['count']")"
check "calibration rows exist" True "$(echo "$I" | j "len(d['calibration']) > 0")"
H=$(curl -s "$B/api/history?category=NeetCode%20150&subcategory=Arrays%20%26%20Hashing&title=Contains%20Duplicate" -H "$AUTH")
check "history returns every review" 4 "$(echo "$H" | j "len(d['reviews'])")"
check "with reveal truth per row" "[False, False, False, True]" \
  "$(echo "$H" | j "list(r['revealed'] for r in d['reviews'])")"
check "and the ratings as pressed" "[3, 3, 4, 4]" \
  "$(echo "$H" | j "list(r['rating'] for r in d['reviews'])")"
# A recall-only review: scheduled like any other, logged as recall, and
# never a clean solve even though it is a timed-looking pass.
check "a recall review is accepted" 200 "$(status -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":3,\"recall\":true}")"
H=$(curl -s "$B/api/history?category=NeetCode%20150&subcategory=Arrays%20%26%20Hashing&title=Contains%20Duplicate" -H "$AUTH")
check "the recall row is logged as such" "[False, False, False, False, True]" \
  "$(echo "$H" | j "list(r['recall'] for r in d['reviews'])")"
check "and bumped the card" 5 "$(curl -s "$B/api/state" -H "$AUTH" | j "next(c['reps'] for c in d['cards'] if c['title'] == 'Contains Duplicate')")"
I=$(curl -s "$B/api/insights" -H "$AUTH")
check "a recall pass is not a clean solve" 1 "$(echo "$I" | j "len(d['cleanSolves'])")"
check "nor a reveal" 1 "$(echo "$I" | j "['reveals'][0]['count']")"
# A Line Drill review: typed into the blanks, so an assisted attempt. It is
# stored with its mode, counted on the stats, and never a clean solve however
# clean it looks. A review that names no mode is a free one.
check "a line review is accepted" 200 "$(status -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":3,\"durationMs\":30000,\"mode\":\"line\"}")"
H=$(curl -s "$B/api/history?category=NeetCode%20150&subcategory=Arrays%20%26%20Hashing&title=Contains%20Duplicate" -H "$AUTH")
check "each row keeps its mode" "['free', 'free', 'free', 'free', 'free', 'line']" \
  "$(echo "$H" | j "list(r['mode'] for r in d['reviews'])")"
I=$(curl -s "$B/api/insights" -H "$AUTH")
check "a line review is not a clean solve" 1 "$(echo "$I" | j "len(d['cleanSolves'])")"
check "the stats count it" 1 "$(curl -s "$B/api/stats" -H "$AUTH" | j "['lineReviews']")"
check "an unknown mode is read as free" 200 "$(status -X POST "$B/api/reviews" -H "$AUTH" -H "$CT" -d "{$REF,\"rating\":3,\"mode\":\"sideways\"}")"
check "and stored as one" "free" \
  "$(curl -s "$B/api/history?category=NeetCode%20150&subcategory=Arrays%20%26%20Hashing&title=Contains%20Duplicate" -H "$AUTH" | j "d['reviews'][-1]['mode']")"
check "history without a token is 401" 401 "$(status "$B/api/history?category=x&subcategory=y&title=z")"
check "history without the key is 422" 422 "$(status "$B/api/history" -H "$AUTH")"

echo "== queues"
# Named lists the client owns and sends whole. Scheduling is elsewhere.
TRACK="NeetCode 150"
QS="{\"queues\":[{\"track\":\"$TRACK\",\"name\":\"Pointers\",\"problems\":[{$REF}]},{\"track\":\"$TRACK\",\"name\":\"Later\",\"problems\":[]}]}"
check "an account starts with no queues" 0 "$(curl -s "$B/api/queues" -H "$AUTH" | j "len(d['queues'])")"
check "putting the set is 204" 204 "$(status -X PUT "$B/api/queues" -H "$AUTH" -H "$CT" -d "$QS")"
Q=$(curl -s "$B/api/queues" -H "$AUTH")
check "both queues come back, in order" "Pointers,Later" "$(echo "$Q" | j "','.join(q['name'] for q in d['queues'])")"
check "with their problems" "Contains Duplicate" "$(echo "$Q" | j "['queues'][0]['problems'][0]['title']")"
check "an empty queue survives" 0 "$(echo "$Q" | j "len(d['queues'][1]['problems'])")"
check "state carries the queues too" 2 "$(curl -s "$B/api/state" -H "$AUTH" | j "len(d['queues'])")"
check "duplicate names are refused" 422 "$(status -X PUT "$B/api/queues" -H "$AUTH" -H "$CT" -d '{"queues":[{"name":"A","problems":[]},{"name":"A","problems":[]}]}')"
check "a blank name is refused" 422 "$(status -X PUT "$B/api/queues" -H "$AUTH" -H "$CT" -d '{"queues":[{"name":"  ","problems":[]}]}')"
check "not a queue set is refused" 422 "$(status -X PUT "$B/api/queues" -H "$AUTH" -H "$CT" -d '{"hello":1}')"
check "queues without a token is 401" 401 "$(status "$B/api/queues")"
check "a guest upgrade merges queues by name" 204 \
  "$(status -X POST "$B/api/import" -H "$AUTH" -H "$CT" -d "{\"cards\":[],\"drafts\":[],\"solved\":[],\"queues\":[{\"name\":\"Later\",\"problems\":[{$REF}]},{\"name\":\"Fresh\",\"problems\":[]}]}")"
Q=$(curl -s "$B/api/queues" -H "$AUTH")
check "a known name gained the problem" 1 "$(echo "$Q" | j "len([q for q in d['queues'] if q['name']=='Later'][0]['problems'])")"
check "a new name was appended" "Pointers,Later,Fresh" "$(echo "$Q" | j "','.join(q['name'] for q in d['queues'])")"
check "putting the two back" 204 "$(status -X PUT "$B/api/queues" -H "$AUTH" -H "$CT" -d "$QS")"

echo "== export and restore"
# The main account's whole history as one file, wiped, and put back.
X=$(curl -s "$B/api/export" -H "$AUTH")
check "the export is a versioned archive" 3 "$(echo "$X" | j "['gleamdrill']")"
check "carrying the queues" 2 "$(echo "$X" | j "len(d['queues'])")"
check "with every review" 7 "$(echo "$X" | j "len(d['reviews'])")"
check "each with its mode" 1 "$(echo "$X" | j "sum(1 for r in d['reviews'] if r['mode'] == 'line')")"
check "each naming its problem" "Contains Duplicate" "$(echo "$X" | j "['reviews'][0]['title']")"
check "the account's settings" "America/New_York" "$(echo "$X" | j "['account']['timezone']")"
check "and the cards" 1 "$(echo "$X" | j "len(d['cards'])")"
EMPTY=$(echo "$X" | python3 -c "import sys,json;d=json.load(sys.stdin);d.update(cards=[],reviews=[],drafts=[],notes=[],queues=[]);print(json.dumps(d))")
check "restoring an empty archive wipes the account" 204 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d "$EMPTY")"
check "no cards remain" 0 "$(curl -s "$B/api/state" -H "$AUTH" | j "len(d['cards'])")"
check "no queues remain" 0 "$(curl -s "$B/api/queues" -H "$AUTH" | j "len(d['queues'])")"
check "no reviews remain" 0 "$(curl -s "$B/api/stats" -H "$AUTH" | j "['totalReviews']")"
check "restoring the export brings it all back" 204 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d "$X")"
check "the card is back" 1 "$(curl -s "$B/api/state" -H "$AUTH" | j "len(d['cards'])")"
check "with its scheduling" "$(echo "$X" | j "['cards'][0]['stability']")" "$(curl -s "$B/api/state" -H "$AUTH" | j "['cards'][0]['stability']")"
check "every review is back" 7 "$(curl -s "$B/api/stats" -H "$AUTH" | j "['totalReviews']")"
check "the line review still a line review" 1 "$(curl -s "$B/api/stats" -H "$AUTH" | j "['lineReviews']")"
check "and the queues" 2 "$(curl -s "$B/api/queues" -H "$AUTH" | j "len(d['queues'])")"
Y=$(curl -s "$B/api/export" -H "$AUTH")
check "and exporting again gives the same file" "$(echo "$X" | j "json.dumps({k: v for k, v in d.items() if k != 'exportedAt'}, sort_keys=True)")" "$(echo "$Y" | j "json.dumps({k: v for k, v in d.items() if k != 'exportedAt'}, sort_keys=True)")"
check "a restored review cannot be undone" 409 "$(status -X DELETE "$B/api/reviews" -H "$AUTH")"
check "a file that is not an export is refused" 422 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d '{"hello":1}')"
# A version 1 file: one flat settings blob, no tracks, no queues. Built from
# the current export so the rest of it is real.
V1=$(echo "$X" | python3 -c "
import sys, json
d = json.load(sys.stdin)
d['gleamdrill'] = 1
d.pop('queues', None)
d['settings'] = {**d['tracks'][0]['settings'], **d.pop('account')}
d.pop('tracks')
print(json.dumps(d))")
check "a version 1 file still restores" 204 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d "$V1")"
check "leaving no queues, as it had none" 0 "$(curl -s "$B/api/queues" -H "$AUTH" | j "len(d['queues'])")"
check "restoring the current export again" 204 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d "$X")"
check "a newer format is refused" 422 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d "$(echo "$X" | python3 -c "import sys,json;d=json.load(sys.stdin);d['gleamdrill']=99;print(json.dumps(d))")")"
check "bad settings in the file are refused" 422 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d "$(echo "$X" | python3 -c "import sys,json;d=json.load(sys.stdin);d['tracks'][0]['settings']['desiredRetention']=0.1;print(json.dumps(d))")")"
check "a bad account hour in the file is refused" 422 "$(status -X POST "$B/api/restore" -H "$AUTH" -H "$CT" -d "$(echo "$X" | python3 -c "import sys,json;d=json.load(sys.stdin);d['account']['dayStartHour']=47;print(json.dumps(d))")")"
check "export without a token is 401" 401 "$(status "$B/api/export")"

echo "== tracks"
# One account, two tracks. Everything below is about the wall between them:
# a budget spent in one, a queue replaced in one, a review undone in one.
TE="tracks-$RANDOM$RANDOM@example.com"
TT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"$TE\",\"password\":\"$PW\"}" | j "['token']")
TA="authorization: Bearer $TT"

check "a new account has no tracks to stand in" 0 "$(curl -s "$B/api/state" -H "$TA" | j "len(d['tracks'])")"
check "and no track to be on" "" "$(curl -s "$B/api/state" -H "$TA" | j "['track']")"

curl -s -o /dev/null -X POST "$B/api/reviews" -H "$TA" -H "$CT" -d "{$REF,\"rating\":3}"
curl -s -o /dev/null -X POST "$B/api/reviews" -H "$TA" -H "$CT" -d "{$GOREF,\"rating\":3}"
S=$(curl -s "$B/api/state" -H "$TA")
check "both tracks now stand in the switcher" 2 "$(echo "$S" | j "len(d['tracks'])")"
check "each with its own card" "1,1" "$(echo "$S" | j "','.join(str(t['cards']) for t in sorted(d['tracks'], key=lambda t: t['track']))")"
check "boot lands on a track that has cards" "True" "$(echo "$S" | j "d['track'] in [t['track'] for t in d['tracks']]")"

# The cards a sitting sees are one track's, and so is the budget.
S=$(curl -s "$B/api/state?track=NeetCode%20150" -H "$TA")
check "?track= scopes the cards" 1 "$(echo "$S" | j "len(d['cards'])")"
check "to that track" "NeetCode 150" "$(echo "$S" | j "['cards'][0]['category']")"
check "and names the track it answered for" "NeetCode 150" "$(echo "$S" | j "['track']")"
G=$(curl -s "$B/api/state?track=NeetCode%20150%20(Go)" -H "$TA")
check "the other track sees only its own" "NeetCode 150 (Go)" "$(echo "$G" | j "['cards'][0]['category']")"
check "a review in one track spends only its own new budget" 1 \
  "$(echo "$G" | j "['today']['newIntroduced']")"
check "and only its own reviews" 1 "$(echo "$G" | j "['today']['reviewsDone']")"

# Stats and insights follow the same wall.
check "stats are one track's" 1 "$(curl -s "$B/api/stats?track=NeetCode%20150" -H "$TA" | j "['totalReviews']")"
check "a track nobody has touched has none" 0 "$(curl -s "$B/api/stats?track=Nothing" -H "$TA" | j "['totalReviews']")"

# Queues: a PUT replaces one track's set and must leave the other's alone.
# This is the single most destructive predicate in the server.
PYQ="{\"queues\":[{\"track\":\"NeetCode 150\",\"name\":\"Mine\",\"problems\":[{$REF}]}]}"
GOQ="{\"queues\":[{\"track\":\"NeetCode 150 (Go)\",\"name\":\"Mine\",\"problems\":[{$GOREF}]}]}"
check "one track's queues go up" 204 "$(status -X PUT "$B/api/queues" -H "$TA" -H "$CT" -d "$PYQ")"
check "the other's too, same name" 204 "$(status -X PUT "$B/api/queues" -H "$TA" -H "$CT" -d "$GOQ")"
check "a name may repeat across tracks" 1 "$(curl -s "$B/api/queues?track=NeetCode%20150" -H "$TA" | j "len(d['queues'])")"
check "and the first track's survived the second's PUT" "Contains Duplicate" \
  "$(curl -s "$B/api/queues?track=NeetCode%20150" -H "$TA" | j "['queues'][0]['problems'][0]['title']")"
# An empty set names no track of its own, so clearing has to say which.
check "clearing a track's queues is 204" 204 \
  "$(status -X PUT "$B/api/queues?track=NeetCode%20150" -H "$TA" -H "$CT" -d '{"queues":[]}')"
check "and actually clears them" 0 \
  "$(curl -s "$B/api/queues?track=NeetCode%20150" -H "$TA" | j "len(d['queues'])")"
check "leaving the other track's queue standing" 1 \
  "$(curl -s "$B/api/queues?track=NeetCode%20150%20(Go)" -H "$TA" | j "len(d['queues'])")"
check "a PUT spanning two tracks is refused" 422 \
  "$(status -X PUT "$B/api/queues" -H "$TA" -H "$CT" -d "{\"queues\":[{\"track\":\"a\",\"name\":\"x\",\"problems\":[]},{\"track\":\"b\",\"name\":\"y\",\"problems\":[]}]}")"

# Undo takes the newest review *in this track*, not the account's newest.
check "a card batch spanning two tracks is refused" 422 \
  "$(status -X POST "$B/api/cards" -H "$TA" -H "$CT" -d "{\"problems\":[{$REF},{$GOREF}]}")"
check "undo in one track is 200" 200 "$(status -X DELETE "$B/api/reviews?track=NeetCode%20150" -H "$TA")"
check "and leaves the other track's review alone" 1 \
  "$(curl -s "$B/api/stats?track=NeetCode%20150%20(Go)" -H "$TA" | j "['totalReviews']")"
check "while its own is gone" 0 \
  "$(curl -s "$B/api/stats?track=NeetCode%20150" -H "$TA" | j "['totalReviews']")"
check "a second undo in an emptied track is 409" 409 \
  "$(status -X DELETE "$B/api/reviews?track=NeetCode%20150" -H "$TA")"

# Settings are per track; the account's knobs are not.
check "one track's limits go up" 200 "$(status -X PUT "$B/api/settings?track=NeetCode%20150" -H "$TA" -H "$CT" -d "$(curl -s "$B/api/settings?track=NeetCode%20150" -H "$TA" | python3 -c "import sys,json;d=json.load(sys.stdin)['settings'];d['newPerDay']=9;d['dayStartHour']=6;print(json.dumps(d))")")"
check "and stay in that track" 9 "$(curl -s "$B/api/settings?track=NeetCode%20150" -H "$TA" | j "['settings']['newPerDay']")"
check "the other track keeps the default" 5 "$(curl -s "$B/api/settings?track=NeetCode%20150%20(Go)" -H "$TA" | j "['settings']['newPerDay']")"
check "but the account's hour is everyone's" 6 "$(curl -s "$B/api/settings?track=NeetCode%20150%20(Go)" -H "$TA" | j "['settings']['dayStartHour']")"
check "a track nobody has opened saves anyway" 200 "$(status -X PUT "$B/api/settings?track=Fresh%20Track" -H "$TA" -H "$CT" -d "$(curl -s "$B/api/settings?track=Fresh%20Track" -H "$TA" | python3 -c "import sys,json;d=json.load(sys.stdin)['settings'];d['reviewsPerDay']=42;print(json.dumps(d))")")"
check "and remembers it" 42 "$(curl -s "$B/api/settings?track=Fresh%20Track" -H "$TA" | j "['settings']['reviewsPerDay']")"

# The export is the whole account, every track.
X2=$(curl -s "$B/api/export" -H "$TA")
# Only a track whose settings were actually changed has a row: an account on
# the defaults everywhere exports none, and restoring defaults them back.
check "an export carries the tuned tracks' settings" "True" \
  "$(echo "$X2" | j "'NeetCode 150' in [t['track'] for t in d['tracks']]")"
check "and every track's cards, whatever their settings" 1 "$(echo "$X2" | j "len(d['cards'])")"
check "and every track's queues" "True" "$(echo "$X2" | j "len(d['queues']) >= 1")"
check "restoring it is 204" 204 "$(status -X POST "$B/api/restore" -H "$TA" -H "$CT" -d "$X2")"
check "with that track's limit intact" 9 "$(curl -s "$B/api/settings?track=NeetCode%20150" -H "$TA" | j "['settings']['newPerDay']")"

echo "== personal API tokens"
# Tokens are made with a signed-in session and act within their scope: read
# makes GET requests only, write may study too, and neither may restore,
# import or manage tokens.
mk_token() { curl -s -X POST "$B/api/tokens" -H "$AUTH" -H "$CT" -d "{\"name\":\"$1\",\"scope\":\"$2\"}"; }
check "creating a token is 201" 201 "$(status -X POST "$B/api/tokens" -H "$AUTH" -H "$CT" -d '{"name":"probe","scope":"read"}')"
RT_BODY=$(mk_token chief read)
RT=$(echo "$RT_BODY" | j "['secret']")
RT_ID=$(echo "$RT_BODY" | j "['token']['id']")
WT_BODY=$(mk_token widget write)
WT=$(echo "$WT_BODY" | j "['secret']")
WT_ID=$(echo "$WT_BODY" | j "['token']['id']")
RA="authorization: Bearer $RT"
WA="authorization: Bearer $WT"
check "a token's secret carries the gdt_ prefix" "True" "$(echo "$RT_BODY" | j "d['secret'].startswith('gdt_')")"
check "and comes back with its scope" "read" "$(echo "$RT_BODY" | j "['token']['scope']")"
check "an unknown scope is refused" 422 "$(status -X POST "$B/api/tokens" -H "$AUTH" -H "$CT" -d '{"name":"x","scope":"admin"}')"
check "a blank name is refused" 422 "$(status -X POST "$B/api/tokens" -H "$AUTH" -H "$CT" -d '{"name":"  ","scope":"read"}')"
L=$(curl -s "$B/api/tokens" -H "$AUTH")
check "the list shows every token" 3 "$(echo "$L" | j "len(d['tokens'])")"
check "and never a secret" "False" "$(echo "$L" | j "any('secret' in t for t in d['tokens'])")"
check "a token never used has no lastUsedAt" None "$(echo "$L" | j "next(t['lastUsedAt'] for t in d['tokens'] if t['name'] == 'chief')")"

check "a read token reads the state" 200 "$(status "$B/api/state" -H "$RA")"
check "and the stats" 200 "$(status "$B/api/stats" -H "$RA")"
check "and who it belongs to" "$EMAIL" "$(curl -s "$B/api/me" -H "$RA" | j "['user']['email']")"
check "HEAD counts as a read" 200 "$(status -I "$B/api/state" -H "$RA")"
check "a read token cannot review" 403 "$(status -X POST "$B/api/reviews" -H "$RA" -H "$CT" -d "{$REF,\"rating\":3}")"
check "with the token_scope code" "token_scope" "$(curl -s -X POST "$B/api/reviews" -H "$RA" -H "$CT" -d "{$REF,\"rating\":3}" | j "['error']")"
check "a read token cannot change settings" 403 "$(status -X PUT "$B/api/settings" -H "$RA" -H "$CT" -d '{}')"
check "using a token stamps lastUsedAt" "True" \
  "$(curl -s "$B/api/tokens" -H "$AUTH" | j "next(t['lastUsedAt'] for t in d['tokens'] if t['name'] == 'chief') is not None")"

check "a write token reviews" 200 "$(status -X POST "$B/api/reviews" -H "$WA" -H "$CT" -d "{$REF,\"rating\":3}")"
check "and undoes" 200 "$(status -X DELETE "$B/api/reviews" -H "$WA")"
check "and exports" 200 "$(status "$B/api/export" -H "$WA")"
check "a write token cannot restore" 403 "$(status -X POST "$B/api/restore" -H "$WA" -H "$CT" -d '{}')"
check "or import" 403 "$(status -X POST "$B/api/import" -H "$WA" -H "$CT" -d '{}')"
check "or list tokens" 403 "$(status "$B/api/tokens" -H "$WA")"
check "or mint one" 403 "$(status -X POST "$B/api/tokens" -H "$WA" -H "$CT" -d '{"name":"x","scope":"write"}')"
check "or revoke one" 403 "$(status -X DELETE "$B/api/tokens?id=$RT_ID" -H "$WA")"

OT=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"tok-$RANDOM$RANDOM@example.com\",\"password\":\"$PW\"}" | j "['token']")
check "another account cannot revoke your token" 404 "$(status -X DELETE "$B/api/tokens?id=$WT_ID" -H "authorization: Bearer $OT")"
check "another account lists none of yours" 0 "$(curl -s "$B/api/tokens" -H "authorization: Bearer $OT" | j "len(d['tokens'])")"
check "a malformed id is 422" 422 "$(status -X DELETE "$B/api/tokens?id=nope" -H "$AUTH")"
check "revoking is 204" 204 "$(status -X DELETE "$B/api/tokens?id=$RT_ID" -H "$AUTH")"
check "a revoked token is 401" 401 "$(status "$B/api/state" -H "$RA")"
check "revoking it again is 404" 404 "$(status -X DELETE "$B/api/tokens?id=$RT_ID" -H "$AUTH")"
check "an unknown gdt_ token is 401" 401 "$(status "$B/api/state" -H "authorization: Bearer gdt_nope")"
check "the write token still works" 200 "$(status "$B/api/me" -H "$WA")"

echo "== isolation and routing"
T2=$(curl -s -X POST "$B/api/auth/signup" -H "$CT" -d "{\"email\":\"other-$RANDOM$RANDOM@example.com\",\"password\":\"$PW\"}" | j "['token']")
check "a second account sees none of the first's cards" 0 "$(curl -s "$B/api/state" -H "authorization: Bearer $T2" | j "len(d['cards'])")"
check "logout is 204" 204 "$(status -X POST "$B/api/auth/logout" -H "$AUTH")"
check "the token is dead after logout" 401 "$(status "$B/api/me" -H "$AUTH")"
check "an unknown route is 404" 404 "$(status "$B/api/nonsense")"
check "health is 200" 200 "$(status "$B/health")"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
