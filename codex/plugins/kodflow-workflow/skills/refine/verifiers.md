# Verifiers: the command that proves a criterion

Read this when you write ACCEPTANCE and VERIFY, or a one-line `/goal`. The
evaluator of `/goal` runs nothing: it judges what the commands print in the
conversation. A verifier is worth what it prints when the work is not done.

| What must be true | Verifier | Guard against a false pass |
|---|---|---|
| something is gone | `! git grep -nE 'oldName' -- src/` exits 0 | run the grep now: it finds at least one line |
| new behaviour | one named test: `go test ./pkg -run '^TestX$' -v` shows the `--- PASS` line of `TestX` | the output names the test; "no tests to run" is a failure |
| a defect is fixed | the same test, seen failing on the base commit | the contract cites the failing output |
| a file or a section exists | `test -s path` exits 0; `grep -cE '^## Name[[:space:]]*$' path` prints 1 | absent today |
| nothing else broke | the project's own check command, from CLAUDE.md or the Makefile | its result today is known: green, or the list of failures already there |
| performance | the benchmark against a saved baseline, with a threshold in figures | same machine, baseline taken before the change |
| CI is green | `gh pr checks <n>`: all pass; or `glab ci status`: success | the commit checked equals `git rev-parse HEAD` |
| only a person can judge | the closest measurable check; the person's check stays out of ACCEPTANCE and VERIFY | tell the user what is left to judge, beside the `/goal` line |

## Rules

- Run each verifier once before handing over. The verifier of a change not yet
  made must fail now. If it passes, it proves nothing: replace it.
- "Nothing else broke" is the exception: it passes today. Run the full check
  once, and write its result in CONTEXT.
- A test command is proof only when its output names the test that ran. An exit
  status of 0 is not enough: most runners exit 0 when no test matches.
- A verifier fails for the reason the criterion names. A missing tool, a wrong
  path or a syntax error is also a failure, and proves nothing: read the output.
- One command per criterion, with the same number. Two facts to prove are two
  criteria.
- Commands run from the root of the repository, with relative paths, and give
  the same result twice. No network, no write outside the repository, no
  deployment unless the criterion is about it.
- Write the expected result as what the reader will see: an exit status, a
  line, a number.

## From a vague criterion to a checkable one

| Vague | Checkable |
|---|---|
| fix the race | `go test -race -count=20 -run '^TestWorkerRun$' -v ./worker` shows 20 `--- PASS` lines of `TestWorkerRun` and no `DATA RACE` |
| make the tests pass | `make test` exits 0, and the two tests that fail today are named as passing |
| faster | `make bench` prints a median under 120 ms; today it prints 210 ms |
| better error message | `./tool --bad 2>&1` prints `unknown option --bad` and exits 2 |
| up to date documentation | `! git grep -n -e '--old-flag' -- docs README.md` exits 0 |

A criterion that no command and no `file:line` can settle does not go in the
contract: the validator refuses a question as a verifier. Put the closest
measurable check in its place, when there is one, and give the user the question
to judge and the expected answer beside the `/goal` line. Never drop it in
silence and never write a command that always passes.
