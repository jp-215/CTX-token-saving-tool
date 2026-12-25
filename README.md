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
