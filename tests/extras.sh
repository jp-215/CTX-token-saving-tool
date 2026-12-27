#!/usr/bin/env bash
# Black-box tests for behavior that tests/acceptance.sh does not cover:
# the startup checks, usage errors, ls order, and the eight changes from
# "Further token savings" in SPEC.md (card, ctx auto, preview, value hints,
# table output, help, named handles, usage log and stats).
# They run against whichever `ctx` is first on PATH:
#
#   PATH="$PWD/bin:$PATH" tests/extras.sh
#
# The prototype is expected to fail most of these. Exits 0 when every test passes.
set -u

command -v ctx >/dev/null 2>&1 || { echo "extras: ctx is not on PATH" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "extras: jq is not on PATH" >&2; exit 2; }

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export CTX_HOME="$WORK/store"
unset CTX_MAX_BYTES CTX_SHAPE_SAMPLE
cd "$WORK" || exit 2
TAB="$(printf '\t')"

pass=0
fail=0
ok()  { pass=$((pass + 1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL  %s\n        %s\n' "$1" "$2"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2] but got [$3]"; fi; }
run() { OUT="$("$@" 2>"$WORK/stderr")"; RC=$?; ERR="$(cat "$WORK/stderr")"; }
has() { if printf '%s\n' "$OUT" | grep -Eq -- "$2"; then ok "$1"; else bad "$1" "no line matched /$2/"; fi; }
hasnt() { if printf '%s\n' "$OUT" | grep -Eq -- "$2"; then bad "$1" "a line matched /$2/"; else ok "$1"; fi; }
errhas() { if printf '%s\n' "$ERR" | grep -Eq -- "$2"; then ok "$1"; else bad "$1" "stderr was [$ERR]"; fi; }
stored() { ctx ls 2>/dev/null | grep -c .; }

jq -n '{
  project: {id: "p_81", name: "Apollo", owner: "dana"},
  tasks: [range(1; 201) | . as $i | {
      id: $i,
      title: "Task \($i)",
      status: (["open", "in_progress", "blocked", "done"] | .[$i % 4]),
      assignee: (["dana", "lee", "priya", "sam", null] | .[$i % 5]),
      tags: (["infra", "frontend", "api"] | .[0:($i % 4)]),
      estimate_hours: ([1, 2, 4, 8, 16] | .[$i % 5]),
      description: "Acceptance criteria and background notes for this task, a sentence or two of plain text."
    } + (if $i % 10 == 0 then {due: "2027-01-15"} else {} end)],
  updated_at: "2026-12-20T18:04:00Z"
}' > sample.json

echo "# startup checks"
mkdir fakebin
printf '#!/bin/sh\necho jq-1.6\n' > fakebin/jq
chmod +x fakebin/jq
OLDPATH="$PATH"
PATH="$WORK/fakebin:$PATH"
run ctx put sample.json
PATH="$OLDPATH"
eq "jq older than 1.7 is refused with exit 1" 1 "$RC"
eq "jq older than 1.7 prints nothing on stdout" "" "$OUT"
errhas "the refusal names the required jq version" '1\.7'
eq "jq older than 1.7 stores nothing" 0 "$(stored)"

echo "# usage errors"
run ctx put --no-such-option sample.json
eq "an unknown put option exits 64" 64 "$RC"
run ctx shape
eq "shape without a handle exits 64" 64 "$RC"
run ctx get
eq "get without a handle exits 64" 64 "$RC"
run ctx rm
eq "rm without a handle exits 64" 64 "$RC"
run ctx put sample.json --label
eq "an option without its value exits 64" 64 "$RC"
eq "usage errors store nothing" 0 "$(stored)"

echo "# help (change 6)"
run ctx help
for c in put card shape get path ls rm; do
  has "help describes $c" "^ctx $c( |$)"
done
has "help mentions --table" '--table'
has "help mentions --force" '--force'
has "help mentions --name" '--name'
has "help lists the exit codes" '64'
n="$(printf '%s' "$OUT" | wc -c | tr -d ' ')"
if [ "$n" -le 1600 ]; then ok "help stays under 1600 bytes"; else bad "help stays under 1600 bytes" "help is $n bytes"; fi
S="$HERE/../snippet.md"
if [ -f "$S" ] && [ "$(wc -c < "$S" | tr -d ' ')" -le 400 ] && grep -q 'ctx help' "$S"; then
  ok "snippet.md is at most 400 bytes and points to ctx help"
else
  bad "snippet.md is at most 400 bytes and points to ctx help" "missing, too long, or no mention of ctx help"
fi

echo "# labels and ls order"
run ctx put sample.json --label "sample export"
H="$OUT"
errhas "put reports the stored size on stderr" '^ctx: stored '
printf '{"later":true}' > later.json
sleep 1
L="$(ctx put later.json --label "later one" 2>/dev/null)"
run ctx ls
eq "ls prints the newest payload first" "$L" "$(printf '%s\n' "$OUT" | head -1 | cut -f1)"
eq "ls lines have five tab-separated fields" 5 "$(printf '%s\n' "$OUT" | head -1 | awk -F'\t' '{print NF}')"
run ctx shape "$H"
has "the shape header shows the label" "^$H .*sample export"
P="$(ctx path "$L" 2>/dev/null)"
run ctx rm "$L"
if [ ! -e "$P" ] && [ ! -e "${P%.json}.meta" ]; then
  ok "rm removes both files of a payload"
else
  bad "rm removes both files of a payload" "files remain beside [$P]"
fi

echo "# named handles (change 7)"
run ctx put sample.json --name sprint
eq "put --name exits 0" 0 "$RC"
eq "put --name prints the name as the handle" "sprint" "$OUT"
eq "naming existing content stores nothing new" 1 "$(stored)"
run ctx get sprint '.project.name' --raw
eq "get resolves a name" "Apollo" "$OUT"
run ctx path sprint
eq "path resolves a name" "$(ctx path "$H" 2>/dev/null)" "$OUT"
run ctx ls
has "ls shows the name in place of the hash" "^sprint$TAB"
run ctx shape sprint
has "the shape header starts with the name" '^sprint '
for bad_name in Sprint 9lives 'a/b' '../x' 'has space' abcdefghijklmnopqrstuvwxyzabcdefg; do
  run ctx put later.json --name "$bad_name"
  eq "put --name rejects [$bad_name] with exit 2" 2 "$RC"
done
eq "a rejected name stores nothing" 1 "$(stored)"
run ctx get nosuchname
eq "an unknown name exits 2" 2 "$RC"
# A name that is also valid hex is looked up as a name first. Names start with a
# letter, so find a payload whose hash does too.
printf '{"n":369}' > c1.json
C1="$(ctx put c1.json 2>/dev/null)"
X=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  printf '{"x":%d}' "$i" > x.json
  X="$(ctx put x.json 2>/dev/null)"
  case "$X" in [a-f]*) break ;; esac
  ctx rm "$X" 2>/dev/null
done
run ctx put later.json --name "${X:0:4}"
run ctx get "${X:0:4}" '.later'
eq "a name is looked up before hash prefixes" "true" "$OUT"
ctx rm "$X" "${X:0:4}" 2>/dev/null
run ctx put c1.json --name sprint
run ctx get sprint '.n'
eq "putting other content under a name moves the name" 369 "$OUT"
run ctx rm sprint
eq "rm by name exits 0" 0 "$RC"
run ctx get sprint
eq "a name whose payload was removed exits 2" 2 "$RC"

echo "# hand-over card (change 1)"
run ctx put sample.json --name sprint --label "Apollo task export" --card
eq "put --card exits 0" 0 "$RC"
eq "the card starts with the handle and label" "ctx sprint  Apollo task export" "$(printf '%s\n' "$OUT" | head -1 | cut -c1-30)"
has "the card header gives the size and token estimate" '^ctx sprint .* KB  ~[0-9]+ tokens minified$'
eq "the second card line says how to read" "read with: ctx get sprint '<jq filter>'" "$(printf '%s\n' "$OUT" | sed -n 2p)"
has "the card carries the path listing" '^\.tasks\[\]\.due +string +in 20 of 200( |$)'
CARD="$OUT"
run ctx card sprint
eq "ctx card prints the same card" "$CARD" "$OUT"
run ctx card "$H"
eq "ctx card accepts a hash handle" 0 "$RC"
run ctx card zzzzzz
eq "ctx card on an unknown handle exits 2" 2 "$RC"
run ctx put c1.json --card
has "a card for an unnamed payload uses the hash handle" "^ctx $C1 "

echo "# table output (change 5)"
run ctx get sprint '[.tasks[] | select(.id <= 2) | {id, title}]' --table
eq "get --table exits 0" 0 "$RC"
eq "get --table prints a header and tab-separated rows" "$(printf 'id\ttitle\n1\tTask 1\n2\tTask 2')" "$OUT"
run ctx get sprint '.tasks[] | select(.id <= 2) | {id, title}' --table
eq "get --table also takes a stream of objects" "$(printf 'id\ttitle\n1\tTask 1\n2\tTask 2')" "$OUT"
run ctx get sprint '[.tasks[] | select(.id == 10 or .id == 11) | {id, due, tags}]' --table
eq "missing keys are empty cells and nested values stay JSON" "$(printf 'id\tdue\ttags\n10\t2027-01-15\t["infra","frontend"]\n11\t\t["infra","frontend","api"]')" "$OUT"
run ctx get sprint '.project.name' --table
eq "get --table leaves a non-table result as JSON" '"Apollo"' "$OUT"
run ctx get sprint '.tasks[0:2] | map(.id)' --table
eq "get --table leaves an array of scalars as JSON" '[1,2]' "$OUT"
run ctx get sprint '[.tasks[] | {id, title}]'
eq "JSON stays the default" "$(jq -c '[.tasks[] | {id, title}]' sample.json)" "$OUT"
run ctx get sprint '.tasks' --table
eq "a table over the limit exits 3" 3 "$RC"
eq "a table over the limit prints nothing on stdout" "" "$OUT"
run ctx get sprint '.tasks' --table --force
eq "--force prints a table over the limit" 201 "$(printf '%s\n' "$OUT" | grep -c .)"
printf '[{"id":9007199254740993,"t":"a\\tb"}]' > big.json
B="$(ctx put big.json 2>/dev/null)"
run ctx get "$B" --table
eq "a table keeps large integers and escapes tabs" "$(printf 'id\tt\n9007199254740993\ta\\tb')" "$OUT"

echo "# value hints (change 4)"
run ctx help
has "help mentions --hints" '--hints'
run ctx card sprint
has "the card lists the values of a field with few distinct values" '^\.tasks\[\]\.status +string +in_progress\|blocked\|done\|open$'
has "the card lists values beside mixed types" '^\.tasks\[\]\.assignee +null\|string +lee\|priya\|sam\|dana$'
has "the card sorts numeric values" '^\.tasks\[\]\.estimate_hours +number +1\|2\|4\|8\|16$'
has "the card shows the range of other numbers" '^\.tasks\[\]\.id +number +1\.\.200$'
has "the card shows a single value" '^\.project\.id +string +p_81$'
has "the card gives no hint for many distinct strings" '^\.tasks\[\]\.title +string$'
has "the card gives no hint for long strings" '^\.tasks\[\]\.description +string$'
has "a hint follows the other notes on a line" '^\.tasks\[\]\.due +string +in 20 of 200  2027-01-15$'
has "the card lists values of array items" '^\.tasks\[\]\.tags\[\] +string +infra\|frontend\|api$'
run ctx shape sprint
hasnt "plain shape shows no hints" '(in_progress\|blocked|1\.\.200|p_81)'
PLAIN="$OUT"
run ctx shape sprint --hints
eq "shape --hints exits 0" 0 "$RC"
has "shape --hints keeps the shape header" '^sprint .*tokens minified'
has "shape --hints lists values" '^\.tasks\[\]\.status +string +in_progress\|blocked\|done\|open$'
eq "shape --hints lists the same paths as plain shape" "$(printf '%s\n' "$PLAIN" | sed 1d | awk '{print $1}')" "$(printf '%s\n' "$OUT" | sed 1d | awk '{print $1}')"
run ctx shape zzzzzz --hints
eq "shape --hints on an unknown handle exits 2" 2 "$RC"
printf '[{"v":"1.2.3","t":"a\\tb","n":"x\\ny","b":true,"e":"","f":1.5},{"v":"1.2","t":"c","n":"z","b":false,"e":"q","f":-2}]' > odd.json
O="$(ctx put odd.json 2>/dev/null)"
run ctx shape "$O" --hints
eq "hints cope with number-like strings" 0 "$RC"
has "number-like strings are listed as they are" '^\.?\[\]\.v +string +1\.2\.3\|1\.2$'
eq "a value with a tab or newline does not break the listing" 9 "$(printf '%s\n' "$OUT" | grep -c .)"
has "a field with control characters gets no hint" '^\.?\[\]\.t +string$'
has "booleans are listed" '^\.?\[\]\.b +boolean +true\|false$'
has "an empty string is shown quoted" '^\.?\[\]\.e +string +""\|q$'
has "fractions and negatives sort as numbers" '^\.?\[\]\.f +number +-2\|1\.5$'
ctx rm "$O" 2>/dev/null

echo "# preview instead of refusal (change 3)"
run ctx help
has "help mentions --preview" '--preview'
before="$(stored)"
run ctx get sprint '.tasks'
eq "without --preview an over-limit get still prints nothing" "" "$OUT"
eq "without --preview an over-limit get still exits 3" 3 "$RC"
eq "without --preview nothing is saved" "$before" "$(stored)"
run ctx get sprint '.tasks' --preview
eq "an over-limit get --preview exits 3" 3 "$RC"
eq "a preview prints nothing on stderr" "" "$ERR"
has "a preview starts with the row count and a handle" '^200 rows, showing 5\. Full result saved as ctx handle [0-9a-f]{6,64}\.$'
eq "the count line comes first" 1 "$(printf '%s\n' "$OUT" | head -1 | grep -c '^200 rows')"
eq "a preview shows the keys once" "$(printf 'id\ttitle\tstatus\tassignee\ttags\testimate_hours\tdescription')" "$(printf '%s\n' "$OUT" | sed -n 2p)"
eq "a preview shows the first five rows" 7 "$(printf '%s\n' "$OUT" | grep -c .)"
has "preview rows are tab-separated" "^1${TAB}Task 1${TAB}in_progress${TAB}lee${TAB}"
PV="$OUT"
R="$(printf '%s\n' "$OUT" | head -1 | sed 's/.*ctx handle \([0-9a-f]*\)\.$/\1/')"
eq "a preview saves one new payload" "$((before + 1))" "$(stored)"
run ctx get "$R" 'length'
eq "the saved handle holds the full result" 200 "$OUT"
run ctx get "$R" '.[199].title' --raw
eq "the saved result can be narrowed further" "Task 200" "$OUT"
run ctx ls
has "the saved result is labelled with its source" "^$R$TAB.*get sprint: \.tasks$"
run ctx get sprint '.tasks' --preview
eq "the same preview twice prints the same thing" "$PV" "$OUT"
eq "the same preview twice saves nothing new" "$((before + 1))" "$(stored)"
run env CTX_PREVIEW=1 ctx get sprint '.tasks'
eq "CTX_PREVIEW=1 turns the preview on" "$PV" "$OUT"
eq "CTX_PREVIEW=1 still exits 3" 3 "$RC"
run env CTX_PREVIEW=0 ctx get sprint '.tasks'
eq "CTX_PREVIEW=0 leaves the refusal in place" "" "$OUT"
run ctx get sprint '.tasks' --table --preview
eq "--table --preview prints the same preview" "$PV" "$OUT"
run ctx get sprint '.tasks[]' --preview
has "a stream of values is counted as rows" '^200 rows, showing 5\. '
eq "a stream of values is saved as one array" "$PV" "$OUT"
run ctx get sprint '.project.name' --preview
eq "a result under the limit is printed as usual with --preview" '"Apollo"' "$OUT"
eq "a result under the limit exits 0 with --preview" 0 "$RC"
eq "a result under the limit saves nothing" "$((before + 1))" "$(stored)"
run ctx get sprint '.tasks' --preview --force
eq "--force wins over --preview" "$(jq -c '.tasks' sample.json)" "$OUT"
eq "--force with --preview exits 0" 0 "$RC"
run env CTX_MAX_BYTES=100 ctx get sprint '[.tasks[].id]' --preview
eq "rows that are not objects are shown as JSON" "$(printf '1\n2\n3\n4\n5')" "$(printf '%s\n' "$OUT" | sed 1d)"
run env CTX_MAX_BYTES=200 ctx get sprint '.tasks[0:4] | map({identifier_of_the_task: .id, estimate_in_hours: .estimate_hours})' --preview
has "fewer than five rows are all shown" '^4 rows, showing 4\. '
run ctx get sprint '.tasks[].description' --raw --preview
eq "--raw --preview exits 3" 3 "$RC"
has "--raw --preview counts the rows" '^200 rows, showing 5\. '
R2="$(printf '%s\n' "$OUT" | head -1 | sed 's/.*ctx handle \([0-9a-f]*\)\.$/\1/')"
run ctx get "$R2" '.[0] | type' --raw
eq "--raw --preview saves JSON strings" "string" "$OUT"
run env CTX_MAX_BYTES=600 ctx get sprint '.tasks' --preview
has "rows too large for the limit are cut to one" '^200 rows, showing 1\. '
eq "a cut preview has a count line, a header and one row" 3 "$(printf '%s\n' "$OUT" | grep -c .)"
run env CTX_MAX_BYTES=150 ctx get sprint '.tasks' --preview
eq "when one row is over the limit only the count line is printed" 1 "$(printf '%s\n' "$OUT" | grep -c .)"
has "the count line then says no rows are shown" '^200 rows, showing 0\. '
run ctx get sprint --preview
eq "a preview of an object exits 3" 3 "$RC"
has "a result that is not rows says so and gives a handle" '^Result is one object, not rows\. Full result saved as ctx handle [0-9a-z_-]+\.$'
has "an object preview lists its top-level paths" '^\.tasks +array +x200( |$)'
hasnt "an object preview stops at the top level" '^\.tasks\[\]'
ctx rm "$R" "$R2" 2>/dev/null

echo "# ctx auto (change 2)"
run ctx help
has "help describes auto" '^ctx auto( |$)'
if grep -q 'ctx auto' "$S"; then ok "snippet.md mentions ctx auto"; else bad "snippet.md mentions ctx auto" "no mention"; fi
# same NAME FILE: passes when ctx auto printed FILE byte for byte, with exit 0 and nothing stored
same() {
  if [ "$RC" -eq 0 ] && cmp -s auto.out "$2" && [ "$(stored)" = "$before" ]; then ok "$1"
  else bad "$1" "exit $RC, $(wc -c < auto.out | tr -d ' ') bytes out, $(stored) stored"; fi
}
auto() { ctx auto "$@" > auto.out 2> auto.err; RC=$?; OUT="$(cat auto.out)"; ERR="$(cat auto.err)"; }
before="$(stored)"
printf '{"a":1}' > small.json
auto < small.json
same "auto passes small JSON through unchanged" small.json
: > none.txt
auto < none.txt
same "auto passes empty input through" none.txt
{ i=0; while [ "$i" -lt 200 ]; do printf 'line %d of plain text\n' "$i"; i=$((i + 1)); done; printf 'no newline at the end'; } > text.txt
auto < text.txt
same "auto passes large text through unchanged" text.txt
eq "auto prints nothing on stderr for text" "" "$ERR"
{ cat sample.json; cat sample.json; } > twice.json
auto < twice.json
same "auto passes two concatenated JSON values through" twice.json
{ printf 'Fetching...\n'; cat sample.json; } > noisy.txt
auto < noisy.txt
same "auto passes JSON with a text line before it through" noisy.txt
CTX_AUTO_BYTES=1000000 auto < sample.json
same "CTX_AUTO_BYTES raises the threshold" sample.json
jq -c '{items: .tasks}' sample.json > out.json
auto < out.json
eq "auto exits 0 for large JSON" 0 "$RC"
eq "auto stores large JSON" "$((before + 1))" "$(stored)"
eq "auto prints nothing on stderr for large JSON" "" "$ERR"
has "auto prints the card in place of large JSON" '^ctx [0-9a-f]{6,64}  [0-9.]+ KB  ~[0-9]+ tokens minified$'
A="$(printf '%s\n' "$OUT" | head -1 | cut -d' ' -f2)"
eq "the card from auto says how to read" "read with: ctx get $A '<jq filter>'" "$(printf '%s\n' "$OUT" | sed -n 2p)"
has "the card from auto carries the listing" '^\.items +array +x200( |$)'
if cmp -s "$(ctx path "$A" 2>/dev/null)" out.json; then ok "auto stores the exact bytes"; else bad "auto stores the exact bytes" "payload differs"; fi
auto --label "task list" --name tasklist < out.json
eq "auto --name and --label head the card" "ctx tasklist  task list  " "$(printf '%s\n' "$OUT" | head -1 | cut -c1-25)"
run ctx get tasklist '.items | length'
eq "a name given to auto resolves" 200 "$OUT"
printf '{"a":[1,2,3,4,5]}' > tiny.json
before="$(stored)"
CTX_AUTO_BYTES=17 auto < tiny.json
same "input of exactly CTX_AUTO_BYTES passes through" tiny.json
CTX_AUTO_BYTES=16 auto < tiny.json
has "input one byte over CTX_AUTO_BYTES is stored" '^ctx [0-9a-f]{6,64}  17 B '
eq "the lowered threshold stored one payload" "$((before + 1))" "$(stored)"
before="$(stored)"
CTX_HOME="$WORK/small.json/store" auto < out.json
same "auto passes its input through when the store cannot be written" out.json
auto --no-such-option < out.json
eq "an unknown auto option exits 64" 64 "$RC"
auto extra.json < out.json
eq "auto takes no file argument" 64 "$RC"
auto --name Bad < out.json
eq "auto rejects a bad name with exit 2" 2 "$RC"
eq "auto with a bad name prints nothing on stdout" "" "$OUT"
CTX_AUTO_BYTES=lots auto < out.json
eq "a CTX_AUTO_BYTES that is not a number exits 64" 64 "$RC"

echo "# usage log and ctx stats (change 8)"
run ctx help
has "help describes stats" '^ctx stats( |$)'
MAIN="$CTX_HOME"
export CTX_HOME="$WORK/logstore"
LOG="$CTX_HOME/log"
# field N LINE: field N of line LINE of the log
field() { sed -n "${2}p" "$LOG" 2>/dev/null | cut -f"$1"; }
run ctx stats
eq "stats with no log exits 0" 0 "$RC"
eq "stats with no log prints only the header" "command${TAB}calls${TAB}bytes" "$OUT"
rm -f "$LOG"
run ctx put sample.json --name s
run ctx get s '.project.name'
run ctx get s '.tasks'
run ctx get zzzzzz
run ctx shape s
SHAPE_BYTES="$(printf '%s\n' "$OUT" | wc -c | tr -d ' ')"
run ctx help
HELP_BYTES="$(printf '%s\n' "$OUT" | wc -c | tr -d ' ')"
run ctx 'no such
command'
eq "an unknown command still exits 64" 64 "$RC"
ctx auto < small.json > /dev/null 2>&1
ctx auto < out.json > auto.out 2>/dev/null
AUTO_H="$(head -1 auto.out | cut -d' ' -f2)"
AUTO_BYTES="$(wc -c < auto.out | tr -d ' ')"
eq "each call appends one line to the log" 9 "$(grep -c . "$LOG" 2>/dev/null)"
eq "every log line has five tab-separated fields" 9 "$(awk -F'\t' 'NF == 5' "$LOG" 2>/dev/null | grep -c .)"
eq "every log line starts with a UTC time" 9 "$(cut -f1 "$LOG" 2>/dev/null | grep -Ec '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$')"
eq "put is logged with its handle, bytes and exit code" "put s 2 0" "$(field 2 1) $(field 3 1) $(field 4 1) $(field 5 1)"
eq "get is logged with the bytes it returned" "get s 9 0" "$(field 2 2) $(field 3 2) $(field 4 2) $(field 5 2)"
eq "an over-limit get is logged with 0 bytes and exit 3" "get s 0 3" "$(field 2 3) $(field 3 3) $(field 4 3) $(field 5 3)"
eq "a bad handle is logged as - with exit 2" "get - 0 2" "$(field 2 4) $(field 3 4) $(field 4 4) $(field 5 4)"
eq "shape is logged with its bytes" "shape s $SHAPE_BYTES 0" "$(field 2 5) $(field 3 5) $(field 4 5) $(field 5 5)"
eq "help is logged" "help - $HELP_BYTES 0" "$(field 2 6) $(field 3 6) $(field 4 6) $(field 5 6)"
eq "an unknown command is logged as ?" "? - 0 64" "$(field 2 7) $(field 3 7) $(field 4 7) $(field 5 7)"
eq "auto passing input through is logged without a handle" "auto - 7 0" "$(field 2 8) $(field 3 8) $(field 4 8) $(field 5 8)"
eq "auto storing input is logged with the new handle" "auto $AUTO_H $AUTO_BYTES 0" "$(field 2 9) $(field 3 9) $(field 4 9) $(field 5 9)"
printf 'not a log line\n' >> "$LOG"
run ctx stats
eq "stats exits 0" 0 "$RC"
eq "stats prints nothing on stderr" "" "$ERR"
eq "stats starts with the command header" "command${TAB}calls${TAB}bytes" "$(printf '%s\n' "$OUT" | head -1)"
has "stats counts calls and bytes per command" "^get${TAB}3${TAB}9$"
has "stats counts put" "^put${TAB}1${TAB}2$"
has "stats counts auto" "^auto${TAB}2${TAB}$((AUTO_BYTES + 7))$"
big="$HELP_BYTES"; bigc=help
[ "$SHAPE_BYTES" -gt "$big" ] && { big="$SHAPE_BYTES"; bigc=shape; }
[ "$((AUTO_BYTES + 7))" -gt "$big" ] && bigc=auto
eq "stats lists the command with the most bytes first" "$bigc" "$(printf '%s\n' "$OUT" | sed -n 2p | cut -f1)"
has "stats has a handle section" "^handle${TAB}calls${TAB}bytes$"
has "stats sums calls and bytes per handle" "^s${TAB}4${TAB}$((SHAPE_BYTES + 11))$"
hasnt "stats leaves out calls without a handle" "^-$TAB"
run ctx stats extra
eq "stats with an argument exits 64" 64 "$RC"
eq "stats is logged too" "stats" "$(tail -1 "$LOG" | cut -f2)"
i=1
while [ "$i" -le 6 ]; do
  printf '{"k":%d}' "$i" | ctx put --name "p$i" > /dev/null 2>&1
  ctx get "p$i" > /dev/null 2>&1
  i=$((i + 1))
done
run ctx stats
eq "stats lists five handles at most" 5 "$(printf '%s\n' "$OUT" | sed '1,/^handle/d' | grep -c .)"
run ctx rm p1 p2
eq "rm of several handles is logged once" "rm p1,p2 0 0" "$(tail -1 "$LOG" | cut -f2-5 | tr '\t' ' ')"
export CTX_HOME="$WORK/nolog"
ctx put sample.json --name s > /dev/null 2>&1
rm -f "$CTX_HOME/log"
mkdir "$CTX_HOME/log"
run ctx get s '.project.name'
eq "a log that cannot be written leaves stdout alone" '"Apollo"' "$OUT"
eq "a log that cannot be written leaves stderr alone" "" "$ERR"
eq "a log that cannot be written leaves the exit code alone" 0 "$RC"
run ctx get s '.tasks'
eq "a log that cannot be written leaves a failing exit code alone" 3 "$RC"
run ctx stats
eq "stats with an unreadable log exits 0" 0 "$RC"
export CTX_HOME="$WORK/trimstore"
i=1
while [ "$i" -le 30 ]; do
  CTX_LOG_BYTES=400 ctx ls > /dev/null 2>&1
  i=$((i + 1))
done
run env CTX_LOG_BYTES=400 ctx path zzzzzz
n="$(wc -c < "$CTX_HOME/log" | tr -d ' ')"
if [ "$n" -le 400 ]; then ok "the log is trimmed to CTX_LOG_BYTES"; else bad "the log is trimmed to CTX_LOG_BYTES" "log is $n bytes"; fi
eq "a trimmed log keeps the newest line" "path" "$(tail -1 "$CTX_HOME/log" | cut -f2)"
eq "a trimmed log keeps whole lines" "$(grep -c . "$CTX_HOME/log")" "$(awk -F'\t' 'NF == 5' "$CTX_HOME/log" | grep -c .)"
if [ "$(grep -c . "$CTX_HOME/log")" -ge 3 ]; then ok "trimming keeps recent lines"; else bad "trimming keeps recent lines" "too few lines left"; fi
run env CTX_LOG_BYTES=lots ctx ls
eq "a CTX_LOG_BYTES that is not a number changes no exit code" 0 "$RC"
eq "a CTX_LOG_BYTES that is not a number prints nothing on stderr" "" "$ERR"
export CTX_HOME="$WORK/small.json/store"
run ctx help
eq "help works when the store cannot be created" 0 "$RC"
eq "help prints nothing on stderr when the store cannot be created" "" "$ERR"
export CTX_HOME="$MAIN"

echo "# paths under a top-level array"
O="$(ctx put odd.json 2>/dev/null)"
run ctx shape "$O"
has "items of a top-level array are listed as .[]" '^\.\[\] +object$'
has "paths under a top-level array are valid jq" '^\.\[\]\.v +string$'
hasnt "no path starts with a bare bracket" '^\['
run ctx card "$O"
has "the card lists a top-level array the same way" '^\.\[\]\.v +string +1\.2\.3\|1\.2$'

echo "# TOON output (get --toon)"
run ctx help
has "help mentions --toon" '--toon'
run ctx get sprint '[.tasks[] | select(.id <= 2) | {id, title}]' --toon
eq "get --toon exits 0" 0 "$RC"
eq "get --toon prints an array of objects as a TOON table" "$(printf '[2]{id,title}:\n  1,Task 1\n  2,Task 2')" "$OUT"
run ctx get sprint '.tasks[] | select(.id <= 2) | {id, title}' --toon
eq "get --toon takes a stream of objects as an array" "$(printf '[2]{id,title}:\n  1,Task 1\n  2,Task 2')" "$OUT"
run ctx get sprint '.project' --toon
eq "get --toon prints an object as key: value lines" "$(printf 'id: p_81\nname: Apollo\nowner: dana')" "$OUT"
run ctx get sprint '{tasks: .tasks[0:2] | map({id, tags})}' --toon
eq "rows that hold arrays use the list form" "$(printf 'tasks[2]:\n  - id: 1\n    tags[1]: infra\n  - id: 2\n    tags[2]: infra,frontend')" "$OUT"
run ctx get sprint '.project.name' --toon
eq "get --toon prints a string bare" "Apollo" "$OUT"
run ctx get sprint '[.tasks[0:3][] | .id]' --toon
eq "get --toon prints an array of scalars inline" "[3]: 1,2,3" "$OUT"
run ctx get sprint '{}' --toon
eq "an empty object is an empty TOON document" "0 " "$RC $OUT"
run ctx get sprint '[]' --toon
eq "an empty array is []" "[]" "$OUT"
run ctx get sprint 'empty' --toon
eq "no result prints nothing with --toon" "0 " "$RC $OUT"
printf '{"a":"x,y","b":"true","c":"","d":"05","e":"line\\nbreak","f":null,"g":-0.0,"h":1.50,"i":9007199254740993,"my-key":[1,"a b"],"j":1e-7,"k":1E3,"l":"caf\\u00e9"}' > quoting.json
Q="$(ctx put quoting.json 2>/dev/null)"
run ctx get "$Q" --toon
eq "get --toon quotes and writes numbers as the TOON spec says" "$(printf 'a: "x,y"\nb: "true"\nc: ""\nd: "05"\ne: "line\\nbreak"\nf: null\ng: 0\nh: 1.5\ni: 9007199254740993\n"my-key"[2]: 1,a b\nj: 1e-7\nk: 1000\nl: café')" "$OUT"
printf '{"u":{"al":{"n":1,"r":"x"},"bo":{"n":2,"r":"y"}},"t":[{"id":1,"p":{"x":1,"y":2}},{"id":2,"p":{"y":4,"x":3}}]}' > keyed.json
K="$(ctx put keyed.json 2>/dev/null)"
run ctx get "$K" --toon
eq "an object of uniform objects is a keyed table, and nested objects a field group" "$(printf 'u[2:]{n,r}:\n  al: 1,x\n  bo: 2,y\nt[2]{id,p{x,y}}:\n  1,1,2\n  2,3,4')" "$OUT"
run ctx get sprint '.project.name' --toon --raw
eq "--raw changes nothing with --toon" "Apollo" "$OUT"
run ctx get sprint '.tasks' --toon
eq "TOON over the limit exits 3" 3 "$RC"
eq "TOON over the limit prints nothing on stdout" "" "$OUT"
run ctx get sprint '.tasks | map({id, title})' --toon --force
eq "--force prints TOON over the limit" 201 "$(printf '%s\n' "$OUT" | grep -c .)"
eq "a forced TOON table declares its row count" "[200]{id,title}:" "$(printf '%s\n' "$OUT" | head -1)"
run ctx get sprint '.tasks' --toon --preview
has "--toon --preview prints the preview" '^200 rows, showing 5\. '
run ctx get sprint '.project' --toon --table
eq "--toon with --table exits 64" 64 "$RC"
eq "--toon with --table prints nothing on stdout" "" "$OUT"
run ctx get sprint '.project'
eq "JSON is still the default after --toon" '{"id":"p_81","name":"Apollo","owner":"dana"}' "$OUT"
ctx rm "$Q" "$K" 2>/dev/null

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
