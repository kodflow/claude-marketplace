#!/usr/bin/env python3
"""The cost guardrails, against a fixture built to break them.

Each check is a cheap regex away from useless: a description budget that reads
only the first line of a wrapped YAML scalar passes a 900-character
description, and a reference check that fires on `git bisect` buries the real
findings. Both happened while this was being written, so the fixture carries
the shapes that fooled it, and the must-NOT-fire cases weigh as much as the
must-fire ones.
"""
import importlib.util, os, pathlib, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
SCRIPT = HERE.parent / "check-context-cost.py"

_spec = importlib.util.spec_from_file_location("check_context_cost", SCRIPT)
cost = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cost)

LONG = "A description long past any budget. " * 12          # ~430 characters
BIG = "x" * (cost.SKILL_SIZE_BUDGET + 1)

BIG_SKILL = "plugins/kodflow-alpha/skills/big/SKILL.md"
CITER = "plugins/kodflow-alpha/skills/citer/SKILL.md"
A = "plugins/kodflow-alpha/agents/"


def write(p, text):
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8")


def fixture():
    root = pathlib.Path(tempfile.mkdtemp())
    alpha = root / "plugins" / "kodflow-alpha"
    beta = root / "plugins" / "kodflow-beta"

    write(alpha / "agents" / "pinned.md",
          "---\nname: pinned\ndescription: Short and pinned.\nmodel: haiku\neffort: low\n---\n\nBody.\n")
    write(alpha / "agents" / "unpinned.md",
          "---\nname: unpinned\ndescription: Short.\nmodel: haiku\n---\n\nBody.\n")
    # The four ways of writing the key and pinning nothing. A check that only
    # proves the line exists reads every one of them as pinned, which is the
    # exact agent it was written to catch.
    write(alpha / "agents" / "empty-effort.md",
          "---\nname: empty-effort\ndescription: Short.\nmodel: haiku\neffort:\n---\n\nBody.\n")
    write(alpha / "agents" / "null-effort.md",
          "---\nname: null-effort\ndescription: Short.\nmodel: haiku\neffort: null\n---\n\nBody.\n")
    write(alpha / "agents" / "tilde-effort.md",
          "---\nname: tilde-effort\ndescription: Short.\nmodel: haiku\neffort: ~\n---\n\nBody.\n")
    write(alpha / "agents" / "commented-effort.md",
          "---\nname: commented-effort\ndescription: Short.\nmodel: haiku\n"
          "effort:  # not decided yet\n---\n\nBody.\n")
    write(alpha / "agents" / "trailing-comment.md",
          "---\nname: trailing-comment\ndescription: Short.\nmodel: haiku\n"
          "effort: low  # deliberate, this one is cheap\n---\n\nBody.\n")
    # The description wraps the way the files in this tree actually wrap it,
    # over indented continuation lines. Reading the first line alone measures 36.
    write(alpha / "agents" / "wordy.md",
          "---\nname: wordy\ndescription: " + LONG[:36] + "\n  " + LONG[36:200] +
          "\n  " + LONG[200:] + "\nmodel: haiku\neffort: low\n---\n\nBody.\n")
    write(alpha / "agents" / "exampled.md",
          "---\nname: exampled\ndescription: 'Does a thing. <example>user asks, agent runs</example>'\n"
          "model: haiku\neffort: low\n---\n\nBody.\n")
    write(alpha / "agents" / "remembers.md",
          "---\nname: remembers\ndescription: Short.\nmodel: haiku\neffort: low\n---\n\n"
          "You have a persistent, file-based memory system, and here is how to use it.\n")

    # An agent body cites other agents and skills exactly as a skill body does,
    # so it can send a session to someone else's `beta-worker` the same way.
    write(alpha / "agents" / "citer-agent.md",
          "---\nname: citer-agent\ndescription: Short.\nmodel: haiku\neffort: low\n---\n\n"
          "Hand the analysis to `beta-worker`.\n"            # bare: owned by kodflow-beta
          "Then `kodflow-beta:beta-skill` finishes it.\n"    # prefixed: correct
          "`big` is ours, so it stays bare.\n"
          "Quality gate: `make lint` — a shell command, not a skill call.\n")

    write(alpha / "skills" / "big" / "SKILL.md",
          "---\nname: big\ndescription: Short.\n---\n\n" + BIG)
    write(alpha / "skills" / "citer" / "SKILL.md",
          "---\nname: citer\ndescription: Short.\n---\n\n"
          "Dispatch `beta-worker` for the analysis.\n"        # bare: owned by kodflow-beta
          "Then `kodflow-beta:beta-skill` finishes it.\n"     # prefixed: correct
          "Run `/beta-skill` by hand if it does not.\n"       # bare slash invocation
          "`kodflow-alpha:big` and `big` are ours, both fine.\n"
          "Quality gate: `make lint` — a shell command, not a skill call.\n"
          "History: `git bisect` likewise.\n"
          "Path `plugins/kodflow-beta/skills/lint/SKILL.md` is a path, not a call.\n"
          "`kodflow-alpha:beta-worker` claims an agent it does not own.\n")

    # Skills: effort pinned, model inherited, unless the skill forks
    for name, fm in (("sk-clean", "model: inherit\neffort: high\n"),
                     ("sk-nomodel", "effort: low\n"),
                     ("sk-noeffort", "model: inherit\n"),
                     ("sk-switch", "model: opus\neffort: high\n"),
                     ("sk-fork", "model: opus\neffort: high\ncontext: fork\n"),
                     ("sk-nulleffort", "model: inherit\neffort: null\n")):
        write(alpha / "skills" / name / "SKILL.md",
              f"---\nname: {name}\ndescription: Short.\n{fm}---\n\nBody.\n")

    write(beta / "agents" / "beta-worker.md",
          "---\nname: beta-worker\ndescription: Short.\nmodel: haiku\neffort: low\n---\n\nBody.\n")
    write(beta / "skills" / "beta-skill" / "SKILL.md",
          "---\nname: beta-skill\ndescription: Short.\n---\n\nBody.\n")
    write(beta / "skills" / "lint" / "SKILL.md",
          "---\nname: lint\ndescription: Short.\n---\n\nBody.\n")
    return root


def lines_fixture():
    """The hand-off checks: every line under test in its own file, so a finding
    names the case. Values: (check, relative path, text, whether it fires)."""
    skill = "---\nname: s\ndescription: Short.\neffort: low\n---\n\n"
    declared = skill.replace("effort: low", "effort: low\narguments:\n- name")
    session = "plugins/kodflow-hooks/hooks/scripts/on-session.sh"
    md = "plugins/kodflow-alpha/skills/s%d/SKILL.md"
    cases = []

    def add(check, fires, text, path=None, head=skill):
        path = path or md % len(cases)
        cases.append((check, path, head + text + "\n" if path.endswith("SKILL.md") else text + "\n", fires))

    sc, tn, ph, co, di = "skill_call", "typed_name", "placeholder", "chain_order", "dead_include"
    add(sc, True, 'Then `Skill(skill="plan", args="--context x")`.')
    add(sc, True, 'Then Skill(\n  skill = "debug"\n).')
    add(sc, True, "echo \"run Skill(skill=\\\"review\\\")\"", "plugins/kodflow-alpha/hooks/a.sh")
    add(sc, True, "const t = 'Skill(skill=\"review\")';", "plugins/kodflow-alpha/hooks/a.ts")
    add(sc, False, 'Then `Skill(skill="kodflow-workflow:plan", args="x")`.')
    for call in ('Skill("plan")', "Skill('plan', 'x')", 'Skill(skill: "plan")', '{skill: "plan"}', '{"skill": "plan"}',
                 "Skill(skill=plan)", 'Skill(args="see plan (v2)", skill="plan")', 'Skill(skill="s0")'):
        add(sc, True, f"Then `{call if call.startswith('Skill') else f'Skill({call})'}`.")
    add(sc, True, "echo \"run Skill(args=\\\"a (b)\\\", skill=\\\"review\\\")\"", "plugins/kodflow-alpha/hooks/b.sh")
    add(sc, False, 'Then `Skill("kodflow-workflow:plan")` or `Skill({skill: "kodflow-workflow:plan"})`.')
    add(sc, False, 'Then `Skill(skill=kodflow-workflow:plan)`, `Skill(args="skill: plan", skill="kodflow-review:adr")`.')
    add(sc, False, 'Then `Skill(skill="code-review", args="max main...HEAD")`, the host\'s own skill.')
    add(sc, False, "`Skill(plan)` allows a skill; `Skill(*)`, `Skill(...)`, `Skill(skill=…)` and "
                   "`Skill(skill=\"<name>\")` are not calls.")
    add(sc, False, "const t = 'Skill(skill=\"review\")';", "plugins/kodflow-alpha/tests/a.ts")

    add(tn, True, "Usage: /plan <description> [options]")
    add(tn, True, "Chain:  /fix → /debug")
    add(tn, True, "Workflow:\n  /search <topic> → /plan <feature>")
    add(tn, True, "  Next: run `/review` on the branch")
    add(tn, True, "Suggested next step: /recap")
    add(tn, True, "Suggested next step:\n  /update --check")
    add(tn, True, "5. Workflow: /project → x", session)
    add(tn, True, "**Usage**: /plan <x>")
    add(tn, True, "**Next step**: `/plan <x>`")
    add(tn, True, "Next step: **/plan**")
    add(tn, True, "**Workflow**: /search → /plan")
    add(tn, True, "Chain: /search ->/plan")
    add(tn, True, "Usage: /feature x\n       /plan y")
    add(tn, True, "Usage:\n```\n/plan <x>\n```")
    add(tn, True, "Usage:\n\n```bash\n/feature x\n\n/plan <x>\n```")
    add(tn, True, "Next steps:\n\n- read it\n- `/plan <x>`")
    add(tn, True, "Next steps:\n\n- read it\n\n- `/plan <x>`")
    add(tn, True, "Next steps:\n1. read it\n\n\n2. `/plan <x>`")
    add(tn, True, "Next steps:\n\n- read it\n\n  then `/plan <x>`\n")
    add(tn, True, "Next steps:\n\n  - read it\n\n  - `/plan <x>`")
    add(tn, True, "Next steps:\n\n- run:\n\n  ```\n  /plan x\n  ```\n\n- read it")
    add(tn, True, "Next steps:\n- run:\n  ```\n  x\n  ```\n- `/plan`")
    add(tn, False, "Next steps:\n\n- run:\n\n  ```\n  x\n  ```\n\nThen `/plan` reads it.")
    add(tn, False, "Next steps:\n\n- run it\n\n```\n/plan x\n```\n\n- `/plan`")
    add(tn, True, "Next steps:\n\n+ run it\n\n+ `/plan`")
    add(tn, True, "Next steps:\n\n1) run it\n\n2) `/plan`")
    # A fence is closed by its own marker, as long and alone
    add(tn, False, "Next steps:\n\n- run:\n\n  ````\n  ```\n  x\n  ````\n\nThen `/plan` reads it.")
    add(tn, False, "Next steps:\n\n- run:\n\n  ```\n  ```sh\n  x\n  ```\n\nThen `/plan` reads it.")
    add(tn, False, "Next steps:\n\n- run:\n\n  ~~~\n  ```\n  x\n  ~~~\n\nThen `/plan` reads it.")
    add(tn, True, "Usage:\n````\n```\n\n/plan <x>\n````")
    add(tn, True, 'echo "  → Run: /update --component hooks"')
    add(tn, True, 'Print: `/debug "x"`')
    add(tn, True, "absent: \"Report 'no ledger' and suggest /project.\"")
    add(tn, True, "Text.", head=skill.replace("description: Short.", "description: Short. Not /plan."))
    add(tn, True, "Text.", head=skill.replace("effort: low", "when_to_use: For one defect\n  use /debug.\neffort: low"))
    add(tn, False, "Text.", head=skill.replace("description: Short.", "description: Short, unlike kodflow-workflow:plan."))
    add(tn, False, "Next: open ~/project and read it")
    add(tn, False, "Usage: /project-x <owner>/project")
    add(tn, False, "Next: open .claude/<slug>/review")
    add(tn, False, "Run: grep -r x */plan")
    add(tn, False, "Usage: /feature x\n`/plan` reads it.")
    add(tn, False, "```\nUsage:\n```\n\n- `/plan` reads it.")
    add(tn, False, "Next steps:\n\nThe `/plan` skill reads it.")
    add(tn, False, "Next steps:\n\n- read it\n\nThe `/plan` skill reads it.")
    add(tn, False, "Next steps:\n\n- read it\n\nThe skill reads it.\n\n- `/plan` too.")
    add(tn, False, "Usage: /kodflow-workflow:plan <description>")
    add(tn, False, "Usage: /feature <what>, writes docs/plan and /plan-b and /plan/x and /plan.md")
    add(tn, False, "`/plan` reads the context, and the next `/review` too.")
    add(tn, False, "Workflow:\n  /search <topic>\n\nThen `/plan` reads it.")
    add(tn, False, "| `Next` | `/plan` |\nNext, the `/plan` label in prose.")
    add(tn, False, "# rule 5 of /plan\necho kodflow-workflow:plan", session)

    add(ph, True, "Name: `$1` if given.")
    add(ph, True, "awk '{print \\\\$2}'")
    add(ph, False, "awk '{print \\$1}' and $ARGUMENTS and ${1}")
    add(ph, True, "Owner: $0.")
    add(ph, True, "awk '{print $0}' f; awk '{print $1}' f")
    add(ph, True, "awk 'length($0) > 5' f")
    add(ph, False, "Owner: $0.", head=declared)
    add(ph, False, "Name: $1.", head=declared)
    add(ph, False, "`$1` is literal in a supporting file.", "plugins/kodflow-alpha/skills/s0/more.md")

    add(co, True, "/feature → /search → /challenge → /goal")
    add(co, True, "/fix -> /kodflow-review:debug --> /refine")
    add(co, True, "/kodflow-workflow:plan → /refine → /challenge → /goal")
    add(co, True, "/fix → /debug   prove the cause\n     → /challenge   debate it")
    add(co, True, "`warmup` → `refine`")
    add(co, True, "/search ──▶ /refine")
    add(co, True, "/plan ──▶ /refine ──▶ /challenge ──▶ /goal")
    add(co, True, "/plan → /refine, then /challenge → /goal")
    add(co, True, "/plan → /challenge and /refine → /goal")
    add(co, True, "/plan → /challenge + /refine → /goal")
    add(co, True, "/refine, then /challenge → /goal")
    add(co, True, "/feature → /search → challenge or refine → /goal")
    add(co, True, "/feature → /search →\n  /challenge → /goal")
    add(co, True, "| `/search` → `/refine` | x |")
    add(co, False, "| `/search` → facts | `/refine` → contract |")
    add(co, False, "/plan →\n  /challenge (arguable) or /refine (settled) → /goal")
    add(co, False, "/plan → /challenge <slug>, /refine <slug> → /goal")
    add(co, False, "/challenge and /refine → /goal")
    add(co, False, "/search →\n\n/refine takes a sentence too.")
    add(co, False, "/search → plan or design → /refine")
    add(co, False, "/project → /warmup → /search <topic> → /kodflow-workflow:plan → /refine → /goal")
    add(co, False, "/search → /plan → /challenge or /refine → /goal")
    add(co, False, "/plan → /challenge | /refine → /goal")
    add(co, False, "/refine -> /goal, and /challenge → /goal")
    add(co, False, "/plan → /review → /refine → /goal")
    add(co, False, "/fix → /debug → the fix, or a plan when it is arguable → /challenge")
    add(co, False, "CLAUDE.md of /project\n  --> read back by /plan  /challenge  /refine")
    add(co, False, "/warmup.\n\nfan-out → merge → challenge")

    add(di, True, "@../_shared/team-mode.md")
    add(di, True, "  @../_shared/team-mode.md", "plugins/kodflow-alpha/skills/s0/inc.md")
    add(di, True, "- @../_shared/x.md")
    add(di, True, "> @../_shared/x.md")
    add(di, True, "1. @../_shared/x.md")
    add(di, True, "+ @../_shared/x.md")
    add(di, True, "1) @../_shared/x.md")
    add(di, True, "@./x.md")
    add(di, False, "- @someone reads it, `@/x` too.")
    add(di, False, "Read `@../_shared/team-mode.md` when it applies.")

    mf = "missing_file"
    add(mf, True, "Run `scripts/ghost.sh --check`.")
    add(mf, True, "It reads `ghost.json`.")
    add(mf, True, "The suite is `ghost.bats`.")
    add(mf, False, "Run `scripts/real.sh`, see `real.sh`.")
    add(mf, False, "`~/x/ghost.sh`, `$DIR/ghost.sh`, `<name>.sh`, `.devcontainer/ghost.sh`, `*.sh`, ghost.sh")
    add(mf, False, "It writes `.claude/settings.json`.")

    root = pathlib.Path(tempfile.mkdtemp())
    write(root / "plugins/kodflow-alpha/skills/s0/scripts/real.sh", "true\n")
    # The owners of the names the calls use
    for owned in ("kodflow-workflow/skills/plan", "kodflow-review/skills/review", "kodflow-review/skills/debug"):
        write(root / "plugins" / owned / "SKILL.md", skill)
    for _, path, text, _ in cases:
        if path != session:
            write(root / path, text)
    # A skill that names its files, by path and by pattern, and one it forgets
    write(root / "plugins/kodflow-beta/skills/named/SKILL.md",
          skill + "Read `one.md`, then `adapters/<lang>.md`, `x/two.md`,"
          " `plan-gate.md`, `_gate.md`, `a.gate.md`.\n")
    for extra in ("one.md", "two.md", "gate.md", "adapters/go.md", "adapters/deep/go.md", "forgotten.md"):
        write(root / "plugins/kodflow-beta/skills/named" / extra, "Text.\n")
    # A copy of _shared is held equal to its source: one finding, in the source
    for plugin in ("kodflow-workflow", "kodflow-review"):
        write(root / "plugins" / plugin / "skills/_shared/team.md", "@../x.md\n")
    return root, cases, session


def run(root, allowlist=None):
    """Findings as {(check, path)} and in full, with the allowlist swapped in.

    The allowlist is module state on purpose: it belongs in the script, where a
    reviewer reads the dated reasons in the diff, not in a data file nobody opens.
    """
    saved = cost.SKILL_SIZE_ALLOWLIST
    cost.SKILL_SIZE_ALLOWLIST = saved if allowlist is None else allowlist
    try:
        found, _, _ = cost.check(root)
    finally:
        cost.SKILL_SIZE_ALLOWLIST = saved
    return {(c, p) for c, p, _ in found}, found


def main():
    root = fixture()
    hits, found = run(root)
    ok, fails = 0, []

    def case(label, condition):
        nonlocal ok
        if condition:
            ok += 1
        else:
            fails.append(label)

    case("an agent with model and effort is clean",  ("model_effort", A + "pinned.md") not in hits)
    case("an agent missing effort is flagged",       ("model_effort", A + "unpinned.md") in hits)
    case("a bare `effort:` is not pinned",           ("model_effort", A + "empty-effort.md") in hits)
    case("`effort: null` is not pinned",             ("model_effort", A + "null-effort.md") in hits)
    case("`effort: ~` is not pinned",                ("model_effort", A + "tilde-effort.md") in hits)
    case("an effort that is only a comment is not pinned",
         ("model_effort", A + "commented-effort.md") in hits)
    case("a real effort with a trailing comment is pinned",
         ("model_effort", A + "trailing-comment.md") not in hits)
    SK = "plugins/kodflow-alpha/skills/"
    case("a skill with effort and model: inherit is clean",  ("model_effort", SK + "sk-clean/SKILL.md") not in hits)
    case("a skill with effort and no model is clean",        ("model_effort", SK + "sk-nomodel/SKILL.md") not in hits)
    case("a skill with no effort is flagged",                ("model_effort", SK + "sk-noeffort/SKILL.md") in hits)
    case("`effort: null` on a skill is not pinned",          ("model_effort", SK + "sk-nulleffort/SKILL.md") in hits)
    case("a skill naming a model is flagged",                ("model_effort", SK + "sk-switch/SKILL.md") in hits)
    case("a forked skill may name its model",                ("model_effort", SK + "sk-fork/SKILL.md") not in hits)
    case("a wrapped description is measured whole",  ("description_budget", A + "wordy.md") in hits)
    case("a short description is clean",             ("description_budget", A + "pinned.md") not in hits)
    case("an <example> in a description is flagged", ("description_budget", A + "exampled.md") in hits)
    case("a copied memory block is flagged",         ("memory_block", A + "remembers.md") in hits)
    case("an oversized SKILL.md is flagged",         ("skill_size", BIG_SKILL) in hits)

    # Every reference message opens with the offending token, so the token is
    # what the assertions read: matching anywhere in the message would find
    # `kodflow-beta:beta-skill` in the suggestion that recommends writing it.
    cited = {m.split("`")[1] for c, p, m in found if c == "plugin_prefix" and p == CITER}
    case("a bare agent of another plugin is flagged",  "beta-worker" in cited)
    case("a bare /skill of another plugin is flagged", "/beta-skill" in cited)
    case("a correctly prefixed reference is clean",    "kodflow-beta:beta-skill" not in cited)
    case("a name the citing plugin owns is clean",     not {"big", "kodflow-alpha:big"} & cited)
    case("a shell command is not a reference",         not {"lint", "git"} & cited)
    case("a path is not a reference",                  not any(t.endswith("SKILL.md") for t in cited))
    case("a prefix naming the wrong owner is flagged", "kodflow-alpha:beta-worker" in cited)

    # The same reference rules, read out of an agent file rather than a skill.
    agent_cited = {m.split("`")[1] for c, p, m in found
                   if c == "plugin_prefix" and p == A + "citer-agent.md"}
    case("a bare reference in an agent is flagged",     "beta-worker" in agent_cited)
    case("a prefixed reference in an agent is clean",   "kodflow-beta:beta-skill" not in agent_cited)
    case("an agent naming its own plugin's skill is clean", "big" not in agent_cited)
    case("a shell command in an agent is not a reference",  "lint" not in agent_cited)

    # The allowlist: an entry silences the file, an entry without a date does
    # not, and one that outlived its file or its reason becomes the finding.
    allowed, _ = run(root, {BIG_SKILL: "2026-09-15: reference material, reduction planned next pass"})
    case("an allowlisted SKILL.md is silent",          ("skill_size", BIG_SKILL) not in allowed)
    undated, _ = run(root, {BIG_SKILL: "too big for now"})
    case("an allowlist entry with no date is flagged", ("skill_size", BIG_SKILL) in undated)
    impossible, _ = run(root, {BIG_SKILL: "2026-13-45: shaped like a date, names no day"})
    case("an allowlist date that is not a calendar date is flagged",
         ("skill_size", BIG_SKILL) in impossible)
    _, shrunk = run(root, {"plugins/kodflow-beta/skills/beta-skill/SKILL.md": "2026-09-15: nothing to see"})
    case("an allowlist entry now under budget is flagged",
         any("already under budget" in m for _, _, m in shrunk))
    _, gone = run(root, {"plugins/kodflow-alpha/skills/vanished/SKILL.md": "2026-09-15: was big once"})
    case("an allowlist entry for a missing file is flagged",
         any("the file is gone" in m for _, _, m in gone))

    # The size is the body's: a long front matter is not what a compaction cuts.
    sized = pathlib.Path(tempfile.mkdtemp())
    for name, size in (("at", 0), ("over", 1)):
        write(sized / "plugins/kodflow-alpha/skills" / name / "SKILL.md",
              f"---\nname: {name}\ndescription: {'d' * 300}\neffort: low\n---\n"
              + "x" * (cost.SKILL_SIZE_BUDGET + size))
    big, sized_found = run(sized, {})
    case("a body at the budget is clean, front matter left out", ("skill_size", SK + "at/SKILL.md") not in big)
    case("a body one character over is flagged",                 ("skill_size", SK + "over/SKILL.md") in big)
    case("the size message says what to do", any("move them up first" in m for _, _, m in sized_found))

    lines_root, line_cases, session = lines_fixture()
    lines_hits, lines_found = run(lines_root, {})
    for check, path, text, fires in line_cases:
        if path == session:                 # one path, several texts: one run each
            write(lines_root / path, text)
            hit = (check, path) in run(lines_root, {})[0]
        else:
            hit = (check, path) in lines_hits
        case(f"{check} {'fires' if fires else 'is silent'} on {text.split('---')[-1].strip()!r}", hit == fires)
    unnamed = {m for c, p, m in lines_found if c == "missing_file" and p.startswith("plugins/kodflow-beta/")}
    case("only the files a SKILL.md never names are flagged",
         sorted(m.split()[4].strip(",") for m in unnamed) == ["adapters/deep/go.md", "forgotten.md", "gate.md"])
    case("a copy of _shared is not reported beside its source",
         {p for c, p, _ in lines_found if c == "dead_include" and "_shared" in p}
         == {"plugins/kodflow-workflow/skills/_shared/team.md"})

    # Warning-by-default is the shape of this gate, not a detail of it: the
    # exit code must stay 0 until somebody opts a check in by name.
    lenient = subprocess.run([sys.executable, str(SCRIPT), str(root)], capture_output=True, text=True)
    case("findings alone do not fail the build", lenient.returncode == 0)
    strict = subprocess.run([sys.executable, str(SCRIPT), str(root)], capture_output=True, text=True,
                            env={**os.environ, "COST_CHECKS_STRICT": "model_effort"})
    case("the run prints what the descriptions weigh",
         any(l.startswith("descriptions: ") and " in skills" in l for l in lenient.stdout.splitlines()))
    case("an opted-in check fails the build", strict.returncode == 1)
    case("a check nobody opted into stays a warning", "[warn] skill_size" in strict.stdout)
    typo = subprocess.run([sys.executable, str(SCRIPT), str(root)], capture_output=True, text=True,
                          env={**os.environ, "COST_CHECKS_STRICT": "model-effort"})
    case("a misspelt check name is refused, not silently ignored",
         typo.returncode != 0 and "unknown check" in typo.stderr)

    total = ok + len(fails)
    if fails:
        print(f"context cost: {len(fails)}/{total} cases wrong")
        for f in fails:
            print("  FAIL " + f)
        return 1
    print(f"context cost: {total}/{total} cases correct")
    return 0


if __name__ == "__main__":
    sys.exit(main())
