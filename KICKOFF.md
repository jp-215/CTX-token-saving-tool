Build `ctx` as specified in SPEC.md. CLAUDE.md has the working rules for this folder.

1. Read SPEC.md and CLAUDE.md. Then run `PATH="$PWD/prototype:$PATH" tests/acceptance.sh` to see the tests pass against the prototype.
2. Build `bin/ctx` by following steps 1 to 6 of the Build plan in SPEC.md. After each step, run `PATH="$PWD/bin:$PATH" tests/acceptance.sh` and fix what fails before you move on. Step 7, the agent trial, is mine to run, so stop before it.
3. Add changes 1, 5, 6 and 7 from "Further token savings" in SPEC.md: the hand-over card, table output for rows, the shorter snippet with `ctx help` carrying the detail, and named handles. Write the acceptance test for each change first.
4. Finish with a short report: what you built, the test results, the defaults you used for open points, and anything left undone.

I may not be watching while you work. If the spec is unclear, take the reading closest to how the prototype behaves, note it in the report, and keep going. Leave git commits and pushes to me.
