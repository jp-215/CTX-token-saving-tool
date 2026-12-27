# ctx hand-off

Everything a local Claude Code session needs to build `ctx`, a command-line tool that keeps large JSON out of a coding agent's context.

| File | What it is |
| --- | --- |
| `SPEC.md` | The design: commands, storage, agent instructions, build plan, test plan, further token savings |
| `CLAUDE.md` | Standing instructions that Claude Code reads in this folder |
| `KICKOFF.md` | The prompt that starts the build |
| `tests/acceptance.sh` | Black-box tests; passing them is the definition of done for the first version |
| `tests/make_sample.py` | Regenerates the 200-task sample behind the figures in `SPEC.md` |
| `prototype/` | A throwaway prototype and three tested jq filters, for reference |

## Start the build

1. Put this folder where you keep projects.
2. Open a Claude Code session in it.
3. Paste the contents of `KICKOFF.md`, or type `Follow KICKOFF.md`.

## Check the result

    PATH="$PWD/prototype:$PATH" tests/acceptance.sh   # passes against the prototype
    PATH="$PWD/bin:$PATH" tests/acceptance.sh         # must pass against the real build

Both need jq 1.7 or later.

## What is built

| File | What it is |
| --- | --- |
| `bin/ctx` | The tool, one bash script. Put `bin/` on PATH, or link `bin/ctx` from a directory that is |
| `lib/` | The jq filters the script calls: `shape.jq`, `shape_hints.jq`, `table.jq`, `toon.jq`, `preview.jq`. Keep `lib/` beside `bin/` |
| `snippet.md` | The instruction snippet for the agent, 345 bytes. Paste it into the agent's instruction file |
| `tests/extras.sh` | Tests for everything `tests/acceptance.sh` does not cover. Run with `PATH="$PWD/bin:$PATH" tests/extras.sh` |

Beyond the six commands in the SPEC.md command reference, the build has all eight changes from "Further token savings":

| Command or option | Does |
| --- | --- |
| `ctx card HANDLE`, `put --card` | Prints the hand-over card: handle, how to read, and every path with value hints |
| `shape --hints` | Adds the value hints to the plain listing: the values of a field with six or fewer short ones, and the range of other numbers |
| `get --table` | Prints an array of objects as a header line and tab-separated rows |
| `get --toon` | Prints the result as TOON (Token-Oriented Object Notation, spec 4.4). Best when rows hold nested objects, or the result is an object keyed by id |
| `get --preview`, `CTX_PREVIEW=1` | An over-limit result is saved as a new payload, and `get` prints the row count, the first five rows and the new handle. It exits 3, as a refusal does |
| `put --name NAME` | Gives a payload a short name to use as its handle |
| `command \| ctx auto [--label TEXT] [--name NAME]` | Passes stdin through, unless it is one JSON value over `CTX_AUTO_BYTES` (default 2000). That is stored, and its card printed instead |
| `ctx stats` | Summarizes the usage log: calls and bytes returned per command, and the five handles that returned the most |

Every call appends one line to `$CTX_HOME/log`: time in UTC, command, handle, bytes written to stdout, exit code. The log holds no filters and no payload data. When it passes `CTX_LOG_BYTES` (default 1000000) it is cut to its newest half.

### Which output format to ask for

Tokens for the same result in each format, on the 200-task sample (o200k tokenizer):

| Result | JSON | `--table` | `--toon` |
| --- | --- | --- | --- |
| 53 flat rows, five columns | 1,528 | 758 | 986 |
| 200 rows with one nested object each | 4,325 | 3,130 | 2,030 |
| Object of 200 uniform objects, keyed by id | 3,524 | 3,524 | 2,060 |
| 200 whole tasks, each with a `tags` array | 11,749 | 8,240 | 14,109 |

Use `--table` for flat rows and `--toon` when the rows hold nested objects or the result is an object of objects. When rows hold arrays, TOON falls back to a list that repeats every key, and costs more than JSON; pick the fields you need first.

`ctx help` is the short reference for all of it.
