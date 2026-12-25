# ctx

`ctx` keeps large JSON out of a coding agent's context. Payloads are stored on disk, the agent holds a short handle, and it reads slices with jq filters. Every design choice exists to save tokens, so anything the tool prints should be as short as it can be while staying unambiguous.

SPEC.md is the design. Read it before changing code.

## Layout

- `bin/ctx`: the tool, one bash script. This is what you build.
- `lib/`: jq filters the script calls. Start from the tested ones in `prototype/`.
- `tests/acceptance.sh`: black-box tests. They run against whichever `ctx` is first on PATH.
- `tests/make_sample.py`: regenerates the 200-task sample behind the figures in SPEC.md.
- `prototype/`: a throwaway prototype that passes the acceptance tests. Use it as a reference for behavior. Do not ship it as it is: it has no jq version check, one line of help, and no named handles.

## Commands

    PATH="$PWD/bin:$PATH" tests/acceptance.sh         # test your build
    PATH="$PWD/prototype:$PATH" tests/acceptance.sh   # see the tests pass against the prototype

## Rules

- The only requirements are bash, jq 1.7 or later, and `sha256sum` or `shasum`. Add no other dependencies.
- Keep the script compatible with bash 3.2, the system bash on macOS: no associative arrays, no `mapfile`, no `${var,,}`.
- Pass the user's filter to jq as one argument after `--`. Never build a shell string from it and never use `eval`.
- Check a handle against its pattern before using it in a file path.
- stdout carries the result and nothing else, so `h=$(ctx put file)` keeps working. Diagnostics go to stderr, one short line each.
- Exit codes are part of the interface: 0 success, 1 bad input or failed filter, 2 bad handle, 3 result over the limit, 64 usage error.
- Write a failing acceptance test before each new behavior, then make it pass. Do not weaken an existing test to get a pass.

## Defaults for open points

SPEC.md leaves these open. Use the defaults below and list them in your final report, so they are easy to change.

- Plain `put` prints only the handle. `put --card` and `ctx card HANDLE` print the hand-over card.
- A named handle (`put --name sprint`) is looked up before hash prefixes. A name starts with a lowercase letter, continues with lowercase letters, digits, `-` or `_`, and is at most 32 characters.
- `get --table` prints an array of flat objects as a header line plus tab-separated rows. JSON stays the default.
- Where SPEC.md and the acceptance tests disagree, the tests win. Note the difference in your report.
