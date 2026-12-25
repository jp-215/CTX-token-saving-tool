#!/usr/bin/env bash
# Black-box acceptance tests for the first version of ctx, as specified in SPEC.md.
# They run against whichever `ctx` is first on PATH:
#
#   PATH="$PWD/bin:$PATH" tests/acceptance.sh
#
# Requires jq 1.7 or later. Exits 0 when every test passes.
set -u

command -v ctx >/dev/null 2>&1 || { echo "acceptance: ctx is not on PATH" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "acceptance: jq is not on PATH" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export CTX_HOME="$WORK/store"
unset CTX_MAX_BYTES CTX_SHAPE_SAMPLE
cd "$WORK" || exit 2

pass=0
fail=0
ok()  { pass=$((pass + 1)); printf 'ok    %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL  %s\n        %s\n' "$1" "$2"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2] but got [$3]"; fi; }
# run CMD...: stdout goes to OUT, stderr to ERR, the exit code to RC
run() { OUT="$("$@" 2>"$WORK/stderr")"; RC=$?; ERR="$(cat "$WORK/stderr")"; }
# has NAME REGEX: passes when a line of OUT matches REGEX
has() { if printf '%s\n' "$OUT" | grep -Eq -- "$2"; then ok "$1"; else bad "$1" "no line matched /$2/"; fi; }
stored() { ctx ls 2>/dev/null | grep -c .; }

# A 200-task payload. Every tenth task has a `due` key, assignee is sometimes null,
# and tags hold zero to three items.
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

echo "# help and usage"
run ctx help
eq "help exits 0" 0 "$RC"
run ctx no-such-command
eq "an unknown command exits 64" 64 "$RC"

echo "# put"
run ctx put sample.json --label "sample export"
H="$OUT"
eq "put exits 0" 0 "$RC"
if [[ "$H" =~ ^[0-9a-f]{6,64}$ ]]; then
  ok "put prints only a hex handle on stdout"
else
  bad "put prints only a hex handle on stdout" "stdout was [$H]"
fi
P="$(ctx path "$H" 2>/dev/null)"
if [ -f "$P" ] && cmp -s "$P" sample.json; then
  ok "the stored file is byte-identical to the input"
else
  bad "the stored file is byte-identical to the input" "path was [$P]"
fi
run ctx put sample.json
eq "the same content gets the same handle" "$H" "$OUT"
eq "the same content is stored once" 1 "$(stored)"
run ctx put - < sample.json
eq "put reads standard input when the file is -" "$H" "$OUT"
run ctx put < sample.json
eq "put reads standard input when no file is given" "$H" "$OUT"

echo "# rejected input"
printf '{"a":' > broken.json
: > empty.json
printf '{"a":1}\n{"a":2}\n' > two.json
for f in broken.json empty.json two.json; do
  run ctx put "$f"
  eq "put rejects $f with exit 1" 1 "$RC"
  eq "put prints nothing on stdout for $f" "" "$OUT"
done
run ctx put missing.json
eq "put on a missing file exits 1" 1 "$RC"
eq "rejected input stores nothing" 1 "$(stored)"

echo "# get"
A='[.tasks[] | select(.status == "open" and .assignee == "dana") | {id, title}]'
run ctx get "$H" "$A"
eq "get exits 0" 0 "$RC"
eq "get prints the filter result, minified" "$(jq -c "$A" sample.json)" "$OUT"
B='[.tasks[].status] | group_by(.) | map({(.[0]): length}) | add'
run ctx get "$H" "$B"
eq "get aggregates inside the filter" "$(jq -c "$B" sample.json)" "$OUT"
run ctx get "$H" '.project.name' --raw
eq "get --raw prints a bare string" "Apollo" "$OUT"
run ctx get "$H"
eq "a result over the limit exits 3" 3 "$RC"
eq "a result over the limit prints nothing on stdout" "" "$OUT"
run ctx get "$H" --force
eq "--force prints a result over the limit" "$(jq -c . sample.json)" "$OUT"
run ctx get "$H" '.tasks['
eq "a filter with a syntax error exits 1" 1 "$RC"
eq "a filter with a syntax error prints nothing on stdout" "" "$OUT"
run ctx get "$H" '-1'
eq "a filter that starts with a dash runs as a filter" "-1" "$OUT"

echo "# exact numbers and text"
printf '{"id":9007199254740993,"s":"caf\\u00e9 \\ud83d\\ude00"}' > exact.json
E="$(ctx put exact.json 2>/dev/null)"
run ctx get "$E" '.id'
eq "an integer above 2^53 comes back unchanged" "9007199254740993" "$OUT"
run ctx get "$E" '.s' --raw
eq "non-ASCII text comes back with the same characters" "café 😀" "$OUT"

echo "# handles"
run ctx get 'zzzzzz'
eq "a handle that matches nothing exits 2" 2 "$RC"
run ctx get '../../etc/passwd'
eq "a path-like handle exits 2" 2 "$RC"
run ctx get 'ab'
eq "a two-character handle exits 2" 2 "$RC"
run ctx get 000000000000
eq "an unknown hex handle exits 2" 2 "$RC"
# The SHA-256 hashes of these two payloads both start with 2854 (285465... and 2854ad...).
printf '{"n":369}' > c1.json
printf '{"n":394}' > c2.json
C1="$(ctx put c1.json 2>/dev/null)"
C2="$(ctx put c2.json 2>/dev/null)"
run ctx get 2854 '.n'
eq "an ambiguous prefix exits 2" 2 "$RC"
run ctx get "$C1" '.n'
eq "the printed handle still resolves after a near-collision" 369 "$OUT"
run ctx get "$C2" '.n'
eq "the second payload resolves by its own handle" 394 "$OUT"
run ctx get 28546 '.n'
eq "a longer unique prefix resolves" 369 "$OUT"

echo "# shape"
run ctx shape "$H"
eq "shape exits 0" 0 "$RC"
has "the shape header starts with the handle" "^$H "
has "shape lists array lengths" '^\.tasks +array +x200( |$)'
has "shape joins the types seen at one path" '^\.tasks\[\]\.assignee +null\|string( |$)'
has "shape shows a range of array lengths" '^\.tasks\[\]\.tags +array +x0\.\.3( |$)'
has "shape marks keys missing from some objects" '^\.tasks\[\]\.due +string +in 20 of 200( |$)'
run ctx shape "$H" --depth 1
if printf '%s\n' "$OUT" | grep -q '^\.tasks\[\]\.id'; then
  bad "--depth limits nesting" "found .tasks[].id at depth 1"
else
  ok "--depth limits nesting"
fi

echo "# ls, labels and rm"
run ctx ls
eq "ls exits 0" 0 "$RC"
has "ls lists the handle" "^$H"
has "ls shows the label" 'sample export'
before="$(stored)"
run ctx rm "$E"
eq "rm exits 0" 0 "$RC"
eq "rm removes the payload from ls" "$((before - 1))" "$(stored)"
run ctx get "$E" '.id'
eq "a removed handle exits 2" 2 "$RC"

echo "# simultaneous put"
jq -c '.tasks |= (. + . + . + .)' sample.json > big.json
( ctx put big.json > o1 2>/dev/null &
  ctx put big.json > o2 2>/dev/null &
  ctx put big.json > o3 2>/dev/null &
  wait )
G="$(cat o1)"
if [ -n "$G" ] && [ "$G" = "$(cat o2)" ] && [ "$G" = "$(cat o3)" ] \
   && cmp -s "$(ctx path "$G" 2>/dev/null)" big.json; then
  ok "three simultaneous puts leave one intact payload"
else
  bad "three simultaneous puts leave one intact payload" "handles were [$G] [$(cat o2)] [$(cat o3)]"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
