# ctx: context handles for coding agents

Dec 24, 2026 · @Manjesh S Prasad

## Summary

`ctx` is a small command-line tool that keeps large JSON out of a coding agent’s context. The JSON is stored on disk and the agent is given a short handle such as `a3f9c2`. The agent then reads only the parts it needs, through the handle.

The starting idea was to compress a JSON payload into a single character. A character cannot contain the data, but it can point to it. `ctx` is that pointer plus the two commands that make it useful: `shape` lists what a payload contains, and `get` returns a slice chosen with a jq filter.

Tokens are saved only for data the agent never reads. A task that needs a few fields from a large payload pays for the shape listing and those fields. A task that reads the whole payload saves nothing.

## Goals and non-goals

The first version does one thing: it lets an agent work with a large JSON payload while reading only a small part of it.

**Goals**

- Keep large JSON out of the agent’s context until a task needs it.
- Stay lossless: the store holds the exact bytes that were put in.
- Make the cheap path the default, so reading a slice is easier than reading everything.
- Work the same for a person at a terminal and for an agent with shell access.
- Stay small: one bash script that depends on jq and a SHA-256 tool.

**Non-goals**

- Compression. Nothing gets smaller if the agent reads all of it.
- A database. There are no indexes, schemas or queries beyond jq.
- Secret storage. Payloads are plain files on disk.
- Formats other than JSON, and stores shared across machines. Both are left for later versions.

## How it works

A payload is stored once and then read in pieces. Only what the agent asks for enters its context.

```mermaid
sequenceDiagram
    participant You as You or a script
    participant Store as ctx store (payload files on disk)
    participant Agent as Coding agent (context window)
    You->>Store: ctx put data.json
    Store-->>You: returns the handle a3f9c2
    You->>Agent: prompt names the handle, not the JSON
    Agent->>Store: ctx shape a3f9c2
    Store-->>Agent: every path with its type and size
    Agent->>Store: ctx get a3f9c2 with a jq filter
    Store-->>Agent: only the rows and fields asked for
```

Only the handle, the shape and a slice reach the agent. The rest of the payload stays on disk.

Read it top to bottom: one `put` by you, then one `shape` and as many `get` calls as the task needs by the agent.

1. **Store.** `ctx put data.json` saves the exact bytes under `~/.ctx` and prints a handle. Putting the same content again returns the same handle.
2. **Hand over.** The prompt names the handle instead of pasting the JSON.
3. **Inspect.** `ctx shape a3f9c2` lists every path in the payload with its type and array sizes. The paths are written in jq syntax, so they can go straight into a filter.
4. **Read.** `ctx get a3f9c2 '<filter>'` runs a jq filter and prints only the result. Results over a size limit are refused, so a careless filter cannot flood the context.
5. **Pass through.** `ctx path a3f9c2` prints the file path, so another command can read the payload without the agent reading it.

### Where the tokens go

The figures below were measured with a prototype on a synthetic 200-task project export of 50.9 KB minified. Token figures are estimates at 4 bytes per token.

| Task | What enters the agent’s context | Bytes | Est. tokens |
| --- | --- | --- | --- |
| Payload pasted inline | The whole payload | 50,904 | 12,700 |
| Lookup: open tasks assigned to one person | Shape listing and 14 rows of id and title | 1,360 | 340 |
| Aggregate: number of tasks per status | Shape listing and one small object | 709 | 175 |
| Full read through `ctx` | Shape listing and the whole payload | 51,561 | 12,900 |

The lookup and the aggregate use under 3% of the inline cost. The full read costs slightly more than pasting, so `ctx` pays off only when a task needs part of a payload.

The table leaves out two fixed costs: the instruction snippet the agent carries each session, and the commands the agent writes. As a starting rule, paste payloads under about 2 KB inline, because the overhead outweighs the saving.

Context is sent again on every turn, so the gap multiplies over a session. Across 20 turns, the pasted payload costs about 254,000 input tokens. The lookup through a handle costs about 14,000, fixed costs included.

## Command reference

`ctx` has six commands. Every command that takes a handle accepts any prefix of four or more characters that matches exactly one payload.

| Command | Does | Prints to stdout |
| --- | --- | --- |
| `ctx put [FILE] [--label TEXT]` | Stores a JSON payload | The handle |
| `ctx shape HANDLE [--depth N] [--all]` | Lists the payload’s paths, types and sizes | A header line, then one line per path |
| `ctx get HANDLE [FILTER] [--raw] [--force]` | Runs a jq filter on the payload | The result, minified |
| `ctx path HANDLE` | Locates the payload file | Its absolute path |
| `ctx ls` | Lists stored payloads | One line per payload, newest first |
| `ctx rm HANDLE...` | Deletes payloads | Nothing |

The example output in this section comes from a prototype run on the 200-task sample. Only the handle was changed, to `a3f9c2`.

### put

`put` reads FILE, or standard input when FILE is omitted or `-`.

- It accepts exactly one JSON value. Empty input, invalid JSON and several concatenated values are rejected with exit code 1, and nothing is stored.
- It stores the bytes unchanged. The handle comes from their SHA-256 hash, so the same content always gets the same handle.
- It prints only the handle on stdout, so `h=$(ctx put data.json)` works. A size line goes to stderr.
- `--label TEXT` attaches a short description that `ls` and `shape` display.

```text
$ ctx put sample.json --label "Apollo task export"
a3f9c2
ctx: stored 66.5 KB (~12726 tokens minified)
```

### shape

`shape` prints a header line, then one line per distinct path in document order. It is the command an agent runs first.

```text
$ ctx shape a3f9c2
a3f9c2  66.5 KB  ~12726 tokens minified  Apollo task export
.                        object
.project                 object
.project.id              string
.project.name            string
.project.owner           string
.tasks                   array          x200
.tasks[]                 object
.tasks[].id              number
.tasks[].title           string
.tasks[].status          string
.tasks[].assignee        null|string
.tasks[].tags            array          x0..3
.tasks[].estimate_hours  number
.tasks[].description     string
.tasks[].tags[]          string
.tasks[].due             string         in 20 of 200
.updated_at              string
```

- Column 1 is the path in jq syntax. Array items are written `[]`, and keys that are not plain identifiers are written `.["odd key"]`.
- Column 2 is every JSON type seen at that path, joined with a vertical bar.
- Column 3 gives array lengths (`x200`, or `x0..3` for a range). For keys missing from some objects, it gives how often they appear (`in 20 of 200`).
- `--depth N` limits nesting to N levels (default 6). A container cut off by the limit ends with `...`.
- By default `shape` reads the first 1,000 items of each array, and says so in a closing note when an array is longer. `--all` reads every item.

### get

`get` runs FILTER, a jq filter, against the payload. The default filter is `.`.

- Output is minified JSON. `--raw` prints strings without quotes, as `jq -r` does.
- If the result is larger than `CTX_MAX_BYTES`, nothing is printed to stdout and the exit code is 3. `--force` prints it anyway.
- A filter that fails to compile or run exits with code 1 and jq’s message on stderr.

The first result below is shortened here; the real output has 14 rows.

```text
$ ctx get a3f9c2 '[.tasks[] | select(.status == "open" and .assignee == "dana") | {id, title}]'
[{"id":9,"title":"Task 9: Tune search ranking"},{"id":45,"title":"Task 45: Fix login redirect"},…]

$ ctx get a3f9c2 '[.tasks[].status] | group_by(.) | map({(.[0]): length}) | add'
{"blocked":18,"done":97,"in_progress":32,"open":53}

$ ctx get a3f9c2
ctx: result is 50904 bytes (~12726 tokens), over the 8000-byte limit. Narrow the filter (select rows, pick fields, or aggregate), or pass --force to print it anyway.
```

### path, ls and rm

`path` prints the absolute path of the stored file. It hands a payload to another program without printing it, as in `python3 report.py "$(ctx path a3f9c2)"`.

`ls` prints one tab-separated line per payload: handle, size, token estimate, time stored in UTC, and label.

```text
$ ctx ls
a3f9c2  66.5 KB  ~12726 tokens  2026-12-25T04:18:25Z  Apollo task export
91701c  4.5 KB   ~1151 tokens   2026-12-25T04:18:25Z  blocked tasks
```

`rm` deletes each named payload and its metadata.

### Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success |
| 1 | Input is not one valid JSON value, a file cannot be read, or the jq filter failed |
| 2 | The handle is malformed, unknown or ambiguous |
| 3 | The result is over the size limit and `--force` was not given |
| 64 | Usage error: unknown command or option |

### Settings

| Variable | Default | Purpose |
| --- | --- | --- |
| `CTX_HOME` | `~/.ctx` | Directory that holds the store |
| `CTX_MAX_BYTES` | `8000` | Largest result `get` prints without `--force`, about 2,000 tokens |
| `CTX_SHAPE_SAMPLE` | `1000` | Items `shape` reads from each array |

Token estimates are the minified size in bytes divided by 4. They show scale and are not exact.

### Added with the further token savings

The build also carries the eight changes from "Further token savings" below. The six commands above behave as described unless an option here is given.

| Command or option | Does | Prints to stdout |
| --- | --- | --- |
| `ctx card HANDLE [--depth N] [--all]`, `put --card` | Builds the hand-over card | A header line, a read line, then the path listing with value hints |
| `shape --hints` | Adds value hints to the listing | The listing, with the values of a field that has six or fewer short ones and the range of other numbers |
| `get --table` | Prints rows as a table | A header line of keys, then one tab-separated row per object. Other results stay JSON |
| `get --toon` | Prints the result as TOON | The result in Token-Oriented Object Notation, spec 4.4, comma-delimited. See "TOON output" below |
| `get --preview`, or `CTX_PREVIEW=1` | Saves an over-limit result as a new payload | The row count, the first five rows as a table, and the new handle. The exit code is still 3 |
| `put --name NAME` | Names the payload | The name, which then works as a handle |
| `command \| ctx auto [--label TEXT] [--name NAME]` | Stores stdin when it is one JSON value over `CTX_AUTO_BYTES` | The card for stored input. Any other input, byte for byte |
| `ctx stats` | Summarizes the usage log | Calls and bytes per command, then the five handles that returned the most bytes |

- A name starts with a lowercase letter, continues with lowercase letters, digits, `-` or `_`, and is at most 32 characters. Names are looked up before hash prefixes and are kept in `~/.ctx/names/`, one file per name.
- A preview of a stream of values saves them as one array. A preview of a single object prints one line with the new handle, then its top-level paths. If five rows do not fit in `CTX_MAX_BYTES`, the preview shows one row, or only the count line.
- A hint is left out for a field with a string over 24 characters or one that contains a control character.
- Every call appends one tab-separated line to `~/.ctx/log`: time in UTC, command, handle, bytes written to stdout, exit code. The log holds no filters and no payload data. A log that cannot be written is ignored.

| Variable | Default | Purpose |
| --- | --- | --- |
| `CTX_PREVIEW` | unset | Set to `1` to make every over-limit `get` print a preview |
| `CTX_AUTO_BYTES` | `2000` | Largest input `ctx auto` passes through when it is JSON |
| `CTX_LOG_BYTES` | `1000000` | Size at which the usage log is cut to its newest half |

## Storage layout and handle format

The store is a directory of plain files, so it can be inspected and repaired by hand.

```text
~/.ctx/
  objects/
    71683a21eedeb36c...fc40.json   the payload, byte for byte as it was put
    71683a21eedeb36c...fc40.meta   one line: time stored, minified size, label
```

**Payload files**

- The file name is the SHA-256 hash of the content in hex, plus `.json`.
- `put` writes to a temporary file in the same directory and renames it into place. An interrupted `put` never leaves a half-written payload.
- The store directory is created with mode 700, because payloads may hold private data.

**Metadata files**

- Each `.meta` file holds one tab-separated line: time stored in UTC, minified size in bytes, and the label.
- The minified size is computed once at `put`, so `ls` and `shape` do not re-read the payload to estimate tokens.

**Handles**

- A handle is the shortest prefix of the hash that is unique in the store, with a minimum of six characters.
- Commands accept any unique prefix of four or more characters and reject anything that is not lowercase hex. That check also blocks path tricks such as `../`.
- A handle given out earlier becomes ambiguous if a later payload shares its prefix. At six characters the chance is about 3% across 1,000 stored payloads; at eight characters it is about 0.01%.

**Numbers**

- Stored bytes are always exact. Output from `get` passes through jq.
- With jq 1.7, integers above 2^53 and long decimals came out unchanged in the prototype when a filter only passed them through. Arithmetic on them falls back to 64-bit floats.
- jq releases before 1.7 convert every number to a 64-bit float when reading. `ctx` requires jq 1.7 or later and checks the version at startup.

**Requirements**

- bash, jq 1.7 or later, and either `sha256sum` or `shasum`.
- The prototype was run only on Linux with bash 5.2 and jq 1.7. macOS ships bash 3.2, and older macOS versions have `shasum -a 256` but no `sha256sum`.

## Agent instructions

The agent needs the snippet below in its instruction file or system prompt. Without it, the agent has no reason to prefer a slice over the whole payload.

The snippet is about 1.3 KB, roughly 320 tokens per session. Copy it as it stands.

```text
## Large JSON: use ctx handles

Large JSON in this project is stored on disk with a tool called `ctx`. You will be given a handle, a short hex string such as `a3f9c2`, in place of the JSON. Anything you print from a payload stays in your context for the rest of the session, so read as little as the task needs.

- Run `ctx shape <handle>` first. It lists every path in the payload with its type and array sizes, and it is small.
- Read data with `ctx get <handle> '<jq filter>'`. Select rows and pick fields in the filter, for example `ctx get a3f9c2 '.tasks[] | select(.status == "open") | {id, title}'`.
- Count, sum and group inside the filter instead of reading rows, for example `ctx get a3f9c2 '[.tasks[].status] | group_by(.) | map({(.[0]): length}) | add'`.
- `ctx get` refuses results over its size limit and exits with code 3. When that happens, narrow the filter. Use `--force` only when the task requires every byte of the result.
- When another command needs the whole payload, pass the file with `"$(ctx path <handle>)"`. You do not need to read it yourself.
- When you produce large JSON yourself, pipe it to `ctx put --label "<what it is>"` and report the handle instead of the content.
- `ctx ls` lists the payloads available, with their labels.
```

Two things make the handover work:

- Name the handle and say what it holds, as in “The sprint export is in ctx handle `a3f9c2`.” A bare handle gives the agent nothing to go on.
- If the agent asks before running shell commands, add `ctx` to its allowed commands. Otherwise every read waits for approval.

## Build plan

Seven steps take the script from an empty file to a measured agent trial. Each step ends with a check that can be run by hand.

- [ ] **1. Skeleton**
  - Build subcommand dispatch, `CTX_HOME` setup, and a startup check for jq 1.7 or later and a SHA-256 tool.
  - Done when `ctx help` prints usage and an unknown command exits with 64.
- [ ] **2. put and path**
  - Validate the input, hash it, write through a temporary file, write the `.meta` line, and print the handle.
  - Done when `cmp "$(ctx path "$(ctx put sample.json)")" sample.json` passes, a second `put` returns the same handle, and invalid input stores nothing.
- [ ] **3. Handle resolution**
  - Write one function that checks the hex pattern, expands a prefix, and fails on zero or several matches.
  - Done when unknown, ambiguous and malformed handles each exit with 2.
- [ ] **4. get**
  - Run the filter into a temporary file, check its size, then print or refuse.
  - Pass the filter to jq as a single argument after `--`. Never build a shell string from it.
  - Done when the lookup and aggregate examples match, an oversized result exits with 3, and `--force` prints it.
- [ ] **5. shape**
  - Start from the reference filter below, then add the header line and column alignment.
  - Done when the output for a sample matches the listing format in the command reference.
- [ ] **6. ls, rm and labels**
  - Done when `ls` shows the newest payload first and `rm` removes both files of a payload.
- [ ] **7. Agent trial**
  - Add the instruction snippet, hand the agent a handle, and run the three tasks in the test plan.
  - Done when token counts with and without `ctx` are recorded for each task.

### Notes from the prototype

- `jq empty` does not validate input well enough: it accepts empty input and several concatenated values. `jq -es 'length == 1'` rejects both.
- A full `shape` walk of a 25.7 MB payload took 18 seconds on two cores. Reading the first 1,000 items of each array took 0.6 seconds, which is why sampling is the default.
- `put` and a filtered `get` each took about 0.5 seconds on that payload.
- In bash, `local f="$(resolve "$h")"` hides a failing exit code. Declare the variable first, then assign it.
- Feed the payload to jq on standard input. jq then reports errors against `<stdin>` and does not repeat the long file path.

### Reference filter for shape

This filter produced the `shape` listings in this document. It prints tab-separated lines; align them with `awk` or `column -t`.

```text
jq -r --argjson depth 6 --argjson sample 1000 -f shape.jq FILE
```

```text
def seg: if test("^[A-Za-z_][A-Za-z0-9_]*$") then "." + . else ".[" + tojson + "]" end;
def walkp($p; $parent; $d):
  [$p, $parent, type, (if type == "array" then length else null end),
   ($d >= $depth and (type == "object" or type == "array") and length > 0)],
  (if $d >= $depth then empty
   elif type == "object" then to_entries[] | .key as $k | .value | walkp($p + ($k | seg); $p; $d + 1)
   elif type == "array" then .[:$sample][] | walkp($p + "[]"; null; $d + 1)
   else empty end);
reduce walkp(""; null; 0) as [$p, $parent, $t, $n, $cut] ({};
  .[$p] |= ((. // {parent: $parent, types: {}, count: 0, lo: null, hi: null, cut: false})
            | .types[$t] += 1
            | .count += 1
            | .cut = (.cut or $cut)
            | if $n == null then . else .lo = ([.lo // $n, $n] | min) | .hi = ([.hi // $n, $n] | max) end))
| . as $all
| (to_entries[]
   | .key as $p | .value as $v
   | [ (if $p == "" then "." else $p end),
       ($v.types | keys | join("|")),
       ([ (if $v.hi == null then empty elif $v.lo == $v.hi then "x\($v.hi)" else "x\($v.lo)..\($v.hi)" end),
          (if $v.parent != null and $v.count < ($all[$v.parent].types.object // 0)
           then "in \($v.count) of \($all[$v.parent].types.object)" else empty end),
          (if $v.cut then "..." else empty end) ] | join("  ")) ]
   | join("\t")),
  (if any($all[]; (.hi // 0) > $sample)
   then "note: arrays longer than \($sample) items were sampled (first \($sample)); pass --all to read every item"
   else empty end)
```

## Test plan

The tests answer two questions: is every result correct, and does the agent spend fewer tokens.

### Correctness

| Case | Expected |
| --- | --- |
| Round trip | The stored file is byte-identical to the input (`cmp`) |
| Same content put twice | Same handle, one payload in the store |
| Invalid JSON, empty input, two concatenated values | Exit 1, nothing stored |
| Large integer such as `9007199254740993` | `get` prints it unchanged |
| Non-ASCII text and escape sequences | Printed with the same characters |
| Unknown, ambiguous or malformed handle such as `../x` | Exit 2 |
| Result over the size limit | Exit 3 and empty stdout; `--force` prints it |
| Filter with a syntax error | Exit 1, jq’s message on stderr |
| Filter that starts with a dash, such as `-1` | Runs as a filter, not as an option |
| Optional keys and mixed types | `shape` shows `in N of M` and the joined types |
| 25 MB payload | `put`, sampled `shape` and a filtered `get` each finish in about a second |
| Two `put` calls at once on the same file | One intact payload |

The prototype passed every case.

### Token savings

Run three tasks on a real payload. Run each one twice: once with the JSON pasted into the prompt, and once with a handle.

| Task | Example prompt | What to expect |
| --- | --- | --- |
| Lookup | “Which open tasks are assigned to Dana?” | Far fewer input tokens with `ctx` |
| Aggregate | “How many tasks are in each status?” | Far fewer input tokens with `ctx` |
| Full read | “Summarize every task in one line each.” | No saving. This run is the control |

How to measure:

- Take token counts from the usage figures the model API returns, summed over every turn of the session. Tool calls add turns, and each turn sends the context again.
- Record input tokens, output tokens, number of turns, and whether the answer was correct.
- Run each case at least three times, because agent behavior varies between runs.
- Keep the model, the prompt wording and the payload the same within each pair.

What counts as a pass:

- Lookup and aggregate give the same answers as the inline runs and use less than half the input tokens. The ratio is less extreme than the byte figures suggest, because the system prompt and tool definitions are paid for either way.
- The full read has no pass mark. Its overhead is the number that shows where the inline threshold belongs.
- The agent rarely uses `--force` or a bare `get`. If it does so often, tighten the instruction snippet or lower `CTX_MAX_BYTES`.

## Further token savings

Once a payload is out of the context, the next largest cost is the number of model turns. The eight changes below cut turns first and output size second.

Token counts in this section come from a real tokenizer, OpenAI’s o200k, used as a stand-in for whichever model the agent runs on. Absolute counts differ by model, but the ratios should hold. On this tokenizer the sample payload is 11,786 tokens minified, against the 12,700 estimated from bytes, and 17,358 tokens pretty-printed.

| # | Change | How it saves tokens | Measured on the sample |
| --- | --- | --- | --- |
| 1 | Hand-over card | `put --card` prints the handle, a usage line and the path listing. Pasted into the prompt, the card removes the `shape` call, which is a whole model turn. | The card is 208 tokens and saves one turn per payload. |
| 2 | `ctx auto` for command output | Piping a command into `ctx auto` passes small output through and replaces large JSON with its card. Payloads that appear mid-session never enter the context in full. | Same saving as a hand `put`, for data nobody stored by hand. |
| 3 | Preview instead of refusal | An over-limit `get` prints the row count, the first rows and a handle for the full result. The call returns something usable, so no turn is wasted. | A five-row preview is 100 tokens. A refusal is 43 tokens plus a retry turn. |
| 4 | Value hints in the listing | Fields with six or fewer distinct short values list them, and other numbers show their range. The agent can write `select(.status == "open")` without first asking which values exist. | Hints add 68 tokens to the listing and save an exploratory call or a failed guess. |
| 5 | Table output for rows | An array of objects prints its keys once, then one tab-separated row per item. | 35% fewer tokens on the two-column lookup (202 to 132), 50% on a five-column result (1,528 to 758), and 30% on a read of every task (11,749 to 8,240). |
| 6 | Shorter standing snippet | The snippet is sent on every turn of every session. Three sentences stay, and the rest moves into `ctx help`. | 326 tokens down to 78. |
| 7 | Short names for handles | Hex costs about one token per character. `put --name sprint` gives a handle that costs one or two tokens. | `a3f9c2` costs about 5 more tokens than `sprint` each time it is written. |
| 8 | Usage log and `ctx stats` | One log line per call records the bytes returned. | No direct saving. It shows which calls cost the most. |

Changes 1, 5, 6 and 7 were built with the first version and the other four after it, so all eight are in `bin/ctx`. The turn savings in rows 1 to 4 are reasoned from how agents call tools; they were not observed with a live agent.

Change 5 also helps the full read, which saved nothing before. Read as a table, every task costs 30% less than the minified JSON.

### Card with value hints and a short name

`ctx put sample.json --name sprint --label "Apollo task export" --card` prints this card, which combines changes 1, 4 and 7. It was assembled from prototype output.

```text
ctx sprint  Apollo task export  66.5 KB  ~12726 tokens minified
read with: ctx get sprint '<jq filter>'
.                        object
.project                 object
.project.id              string         p_81
.project.name            string         Apollo
.project.owner           string         dana
.tasks                   array          x200
.tasks[]                 object
.tasks[].id              number         1..200
.tasks[].title           string
.tasks[].status          string         done|open|in_progress|blocked
.tasks[].assignee        null|string    sam|dana|lee|priya
.tasks[].tags            array          x0..3
.tasks[].estimate_hours  number         1|2|4|8|16
.tasks[].description     string
.tasks[].tags[]          string         infra|frontend|docs|billing|api
.tasks[].due             string         in 20 of 200
.updated_at              string         2026-12-20T18:04:00Z
```

### Preview in table form

An over-limit `get` returns this in place of a refusal, which combines changes 3 and 5. Real output separates columns with tabs, and the handle shown is illustrative.

```text
53 rows, showing 5. Full result saved as ctx handle 7be2a1.
id  title                           status  assignee  estimate_hours
2   Task 2: Migrate user table      open              16
3   Task 3: Fix login redirect      open    sam       16
4   Task 4: Write onboarding guide  open              2
9   Task 9: Tune search ranking     open    dana      16
19  Task 19: Set up CI pipeline     open    priya     8
```

### Shorter snippet

```text
## Large JSON: ctx handles

Large JSON is kept on disk and you get a handle in its place. Read it with `ctx get <handle> '<jq filter>'`, and select rows, pick fields or aggregate inside the filter, because anything you print stays in your context. Pipe commands that may print large JSON through `ctx auto`. `ctx help` lists the other commands.
```

### Effect on the lookup task

| Measure | First version | With changes 1, 5, 6 and 7 |
| --- | --- | --- |
| Model turns | 3 | 2 |
| Tokens that `ctx` adds to the context | 703 | 449 |
| Input tokens for the whole task | 30,516 | 20,083 |

The whole-task figures assume a base context of 10,000 tokens for the system prompt, tool definitions and history, which is sent again on every turn. The task uses about a third fewer input tokens, and nearly all of that saving is the turn that no longer happens.

### TOON output

`get --toon` prints a result in TOON (Token-Oriented Object Notation, https://github.com/toon-format/spec). It is a second layer on top of the handle: the handle keeps data out of the context, and TOON shrinks some of the slices that do come in. The payload on disk stays JSON.

The encoder is `lib/toon.jq`, so the tool still needs only bash and jq. It targets spec version 4.4. It passes all 160 encoder fixtures that ship with the spec, and its output was byte-identical to the reference encoder (`@toon-format/toon` 4.4.0) on 15,000 generated values across the comma, pipe and tab delimiters. Neither check is part of the repository's tests, because both need Node. jq ends the output with a newline, which the spec leaves off. Numbers are written from their own digits, so integers above 2^53 stay exact.

Tokens for the same result in each format, on the 200-task sample:

| Result | JSON | `--table` | `--toon` |
| --- | --- | --- | --- |
| Lookup: 14 rows of id and title | 202 | 132 | 178 |
| 53 flat rows, five columns | 1,528 | 758 | 986 |
| 200 rows with one nested object each | 4,325 | 3,130 | 2,030 |
| Object of 200 uniform objects, keyed by id | 3,524 | 3,524 | 2,060 |
| 200 whole tasks, each with a `tags` array | 11,749 | 8,240 | 14,109 |

- On flat rows `--table` wins. TOON indents every row and has to quote any string that holds a colon, such as the task titles.
- TOON wins where `--table` has no answer: a nested object becomes a field group in the header (`who{assignee,status}`), and an object of uniform objects becomes a table whose rows carry their keys. It uses 35% fewer tokens than `--table` on the first and 42% fewer than JSON on the second.
- When rows hold arrays, TOON falls back to a list that repeats every key, and costs 20% more than JSON. Pick fields in the filter first.

So `--toon` is an option and JSON stays the default. `--toon` and `--table` cannot be combined, and `--raw` changes nothing with `--toon`.

### Tested and dropped

- Removing the alignment padding from the listing saved nothing: 178 tokens with padding and 178 without.
- A denser listing with one line per object saved 71 tokens (178 to 107). The agent would have to rebuild each path, and one wrong path costs a turn, so the path listing stays.

### Settings outside the tool

- Keep the snippet and the cards at the start of the prompt, so they stay in the cached prefix where the provider discounts repeat reads.
- Let the agent framework drop old tool results from the context. Any slice can be fetched again by handle.

### Reference filter for table output

This filter produced the table figures above. Run it on the result of the agent’s filter with `jq -r -f table.jq`.

```text
def cell: if type == "object" or type == "array" then tojson else . end;
if type == "array" and length > 0 and all(.[]; type == "object") then
  (reduce (.[] | keys_unsorted[]) as $k ([]; if index($k) then . else . + [$k] end)) as $cols
  | ($cols | @tsv), (.[] as $r | [$cols[] as $c | $r[$c] | cell] | @tsv)
else tojson end
```

## Open questions

Nine decisions are still open. Each has a starting choice, so none of them blocks the build.

| Question | Starting choice | Alternative |
| --- | --- | --- |
| Name | `ctx`, as a placeholder | Any name that does not clash with a command already on your machines |
| Store location | `~/.ctx`, shared by all projects | A `.ctx/` folder inside each project, if the agent’s sandbox cannot read the home directory |
| Handle style | Six-character hash prefix | Eight characters for larger stores, or named handles such as `sprint`, which describe themselves and cost about 5 fewer tokens each time they are written |
| Oversized results | `get` refuses them | Save the result as a new payload and return its handle, so the agent can narrow it further |
| Retention | Payloads stay until `rm` | A cleanup command that removes payloads older than a set age |
| Wide or irregular payloads | Depth limit and array sampling in `shape` | A cap on listed lines, and one `[]` entry for objects with many keys |
| Other formats | JSON only | CSV and log files, with a line-based `get` |
| Several machines | One local store | Shared object storage behind the store, so agents on different machines resolve the same handles |
| Implementation language | bash | Python or Go, if sampling, token counting or new formats outgrow a shell script |
