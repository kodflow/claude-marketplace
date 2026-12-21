#!/usr/bin/env python3
"""The /flow map against the skills of the tree.

The drawings and the cards are laid out by hand, so nothing but this test
notices a skill without a card, a card that shows an option the skill dropped,
or a drawing with a character that --ascii cannot print. Each rule is first
run on a planted defect: a check that finds nothing in a broken map proves
nothing about the real one.
"""
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(os.environ.get("FLOW_ROOT") or pathlib.Path(__file__).resolve().parents[2])
FLOW = ROOT / "plugins/kodflow-workflow/skills/flow"
WIDTH = 88
NOT_A_SKILL = {"goal"}
PER_PROJECT = "kodflow-gamedev"          # one line in the index, no card
# Claude Code owns these short names: a card must give the full one.
HOST_NAMES = {"project", "plan", "recap", "usage", "update", "review", "debug"}
VIEWS = ("map", "path", "artifacts", "hooks", "agents", "choose")


def skills(root):
    """{name: (plugin, argument-hint)} of every skill in the tree."""
    found = {}
    for path in sorted(root.glob("plugins/*/skills/*/SKILL.md")):
        front = path.read_text(encoding="utf-8").split("\n---", 1)[0]
        hint = re.search(r"^argument-hint:[ \t]*(.*(?:\n[ \t]+.*)*)", front, re.M)
        found[path.parent.name] = (path.parts[-4], hint.group(1) if hint else "")
    return found


def cards(text):
    """{name: body} of every `## /name` section."""
    parts = re.split(r"^## /([a-z0-9-]+).*$", text, flags=re.M)
    return dict(zip(parts[1::2], parts[2::2]))


def normal(options):
    """An argument list without quotes, escapes, spacing and --help."""
    text = re.sub(r"[\\'\"\s]", "", options)
    return text.replace("|[--help]", "").replace("[--help]", "").replace("|--help", "")


def problems(installed, reference, diagrams):
    found = []
    have = cards(reference)
    for name, (plugin, hint) in sorted(installed.items()):
        if plugin == PER_PROJECT:
            if f"`/{name}`" not in reference.split("\n---", 1)[0]:
                found.append(f"{name}: missing from the {PER_PROJECT} line of the index")
            continue
        if name not in have:
            found.append(f"{name}: no card")
            continue
        body = have[name]
        head = body.strip().split("\n", 1)[0]
        if not head.startswith(f"`{plugin}`"):
            found.append(f"{name}: the card does not name {plugin}")
        if re.search(r"\b(opus|sonnet|haiku)\b", body, re.I):
            found.append(f"{name}: the card names a model")
        typed = re.search(r"^\*\*Type\*\* `/(\S+)[ \t]*(.*)`$", body, re.M)
        if not typed:
            found.append(f"{name}: no Type line")
            continue
        command, options = typed.groups()
        if command not in (name, f"{plugin}:{name}"):
            found.append(f"{name}: the Type line names /{command}")
        elif name in HOST_NAMES and command == name:
            found.append(f"{name}: the Type line needs the full name /{plugin}:{name}")
        if normal(options) != normal(hint):
            found.append(f"{name}: Type says {options!r}, argument-hint says {hint!r}")
    for name in sorted(set(have) - set(installed) - NOT_A_SKILL):
        found.append(f"{name}: a card, but no such skill")
    title = re.search(r"^║.*$", diagrams, re.M)
    if title and re.search(r"\d", title.group(0)):
        found.append("the title of the map carries a count")
    return found


def view(*args):
    return subprocess.run(["bash", str(FLOW / "scripts/flow-view.sh"), *args],
                          capture_output=True, text=True, encoding="utf-8")


def main():
    failures = []

    def check(name, good, detail=""):
        if not good:
            failures.append(f"{name}{': ' + detail if detail else ''}")

    # The rules, on a planted map.
    tree = {"plan": ("kodflow-workflow", "<what> [--goal] [--help]"), "lint": ("kodflow-review", "'[path]'"),
            "move": (PER_PROJECT, "")}
    good = ("Per project: `/move`\n\n---\n\n## /plan\n\n`kodflow-workflow` · **P**\n\n"
            "**Type** `/kodflow-workflow:plan <what> [--goal]`\n\n---\n\n"
            "## /lint\n\n`kodflow-review` · **L**\n\n**Type** `/lint [path]`\n\n---\n\n## /goal — not a skill\n")
    title = "║  kodflow — the work loop  ║\n"
    check("a right map passes", problems(tree, good, title) == [], str(problems(tree, good, title)))
    for label, reference, diagrams, expected in (
        ("no card", good.replace("## /lint", "## Lint"), title, "lint: no card"),
        ("ghost card", good + "## /gone\n\n`x` · **G**\n", title, "gone: a card, but no such skill"),
        ("model", good.replace("review` · **L", "review` · opus · **L"), title, "lint: the card names a model"),
        ("option", good.replace(" [--goal]", ""), title, "plan: Type says"),
        ("bare name", good.replace("/kodflow-workflow:plan", "/plan"), title, "plan: the Type line needs the full name"),
        ("wrong name", good.replace("`/lint", "`/lynt"), title, "lint: the Type line names /lynt"),
        ("per project", good.replace("`/move`", ""), title, "move: missing"),
        ("count", good, title.replace("loop", "loop, 24 skills"), "the title of the map carries a count"),
    ):
        got = problems(tree, reference, diagrams)
        check(f"planted defect, {label}", any(g.startswith(expected) for g in got), str(got))

    # The real map.
    installed = skills(ROOT)
    check("the tree holds skills", len(installed) > 20, str(len(installed)))
    reference = (FLOW / "reference.md").read_text(encoding="utf-8")
    diagrams = (FLOW / "diagrams.md").read_text(encoding="utf-8")
    for problem in problems(installed, reference, diagrams):
        check(problem, False)

    # The printer.
    legend = view("path").stdout.rstrip().split("\n\n")[-1]
    check("the legend names the host's own commands", "/kodflow-workflow:project" in legend, legend)
    for name in VIEWS:
        plain, seven = view(name), view(name, "--ascii")
        check(f"{name} prints", plain.returncode == 0 and len(plain.stdout.splitlines()) > 10, plain.stderr)
        body = plain.stdout.split("\n\n  legend ")[0].rstrip("\n")
        check(f"{name} is printed as stored", f"```text\n{body}\n```" in diagrams)
        check(f"{name} fits {WIDTH} columns", all(len(line) <= WIDTH for line in plain.stdout.splitlines()))
        check(f"{name} --ascii is 7-bit", seven.stdout.isascii(),
              str(sorted({c for c in seven.stdout if ord(c) > 126})))
        check(f"{name} --ascii keeps the columns",
              [len(line) for line in plain.stdout.splitlines()] == [len(line) for line in seven.stdout.splitlines()])
        check(f"all holds {name}", body in view("all").stdout)
    for name in sorted(cards(reference)):
        got = view("card", name)
        check(f"card {name}", got.returncode == 0 and got.stdout.startswith(f"## /{name}")
              and got.stdout.count("\n## ") == 0, got.stderr)
    for args in ((), ("nope",), ("card",), ("card", "nope"), ("card", "../x"), ("map", "extra")):
        got = view(*args)
        check(f"flow-view.sh {' '.join(args)} exits 2", got.returncode == 2 and not got.stdout)

    for failure in failures:
        print(f"FAIL {failure}")
    print(f"flow map: {len(installed)} skills, {len(failures)} problem(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
