#!/usr/bin/env python3
"""validate-frontmatter.py refuses what the model policy forbids.

Three rules are new and each is one typo away from never firing: an effort
spelt `extra-high` would load as nothing, an agent pinned to a gated model
would run every spawn on it, and a missing gated list would pass every agent
as clean. So each is planted in a fixture and must be refused, next to the
shapes that must pass. The scratch-reproduction Write rule (#105) gets the
same treatment: each grant shape refused without Write, each near miss passed.
"""
import importlib, json, pathlib, subprocess, sys, tempfile, time

GEN = pathlib.Path(__file__).resolve().parents[1] / "validate-frontmatter.py"
GATED = "plugins/kodflow-workflow/skills/_shared/gated-models.txt"
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f" — {detail}"))
    fails += 0 if ok else 1


def fixture(agent_fm="model: sonnet\neffort: medium\n", skill_fm="model: inherit\neffort: low\n", gated=True,
            agent_body="Body."):
    root = pathlib.Path(tempfile.mkdtemp())
    a = root / "plugins/kodflow-demo/agents/demo.md"
    k = root / "plugins/kodflow-demo/skills/demo/SKILL.md"
    for p in (a, k):
        p.parent.mkdir(parents=True, exist_ok=True)
    a.write_text(f"---\nname: demo\ndescription: A demo agent.\n{agent_fm}---\n\n{agent_body}\n", encoding="utf-8")
    k.write_text(f"---\nname: demo\ndescription: A demo skill.\n{skill_fm}---\n\nBody.\n", encoding="utf-8")
    if gated:
        g = root / GATED
        g.parent.mkdir(parents=True, exist_ok=True)
        g.write_text("# gated\nfable   # a trailing comment keeps the token\n", encoding="utf-8")
    return root


def run(root):
    r = subprocess.run([sys.executable, str(GEN), str(root)], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


rc, out = run(fixture())
check("a pinned agent and an inheriting skill pass", rc == 0, out)
for effort in ("low", "medium", "high", "xhigh", "max"):
    rc, out = run(fixture(agent_fm=f"model: opus\neffort: {effort}\n"))
    check(f"effort {effort} passes", rc == 0, out)
rc, out = run(fixture(agent_fm="model: claude-opus-5-5\neffort: high\n"))
check("a full model id passes", rc == 0, out)

for name, kw in (
    ("an agent effort outside the five levels", dict(agent_fm="model: sonnet\neffort: extra-high\n")),
    ("a skill effort outside the five levels", dict(skill_fm="model: inherit\neffort: hgh\n")),
    ("an unknown skill model", dict(skill_fm="model: gpt\neffort: low\n")),
    ("an agent pinned to fable", dict(agent_fm="model: fable\neffort: high\n")),
    ("an agent pinned to a full gated id", dict(agent_fm="model: claude-fable-5-1\neffort: high\n")),
    ("a tree without the gated list", dict(gated=False)),
):
    rc, out = run(fixture(**kw))
    check(f"refuses {name}", rc == 1, out)

rc, out = run(fixture(skill_fm="model: fable\neffort: high\ncontext: fork\n"))
check("a skill may name a gated model: the hooks gate it at run time", rc == 0, out)
# #105: a Command scope that runs a Go or Cargo test runner under the scratch
# directory needs an effective Write, or the reproduction cannot be written.
AGENT = "plugins/kodflow-demo/agents/demo.md"
LACK = "Command scope runs tests under the scratch directory but tools lack Write"
DENIED = "Command scope runs tests under the scratch directory but disallowedTools removes Write"


def scope(grant, scratch=True):
    tail = " Reproduce under the scratch directory the brief names." if scratch else ""
    return f"## Command scope\n\n- `{grant}`\n{tail}\n\n## Role\n\nReviewer."


def agent(tools=None, disallowed=None):
    fm = "model: sonnet\neffort: medium\n"
    if tools is not None: fm += f"tools: {tools}\n"
    if disallowed is not None: fm += f"disallowedTools: {disallowed}\n"
    return fm


for name, fm, body, reason in (
    ("Bash(go test:*) under scratch without Write", agent("Read, Bash"), scope("Bash(go test:*)"), LACK),
    ("broad Bash(go:*) under scratch without Write", agent("Read, Bash"), scope("Bash(go:*)"), LACK),
    ("Bash(cargo test:*) under scratch without Write", agent("Read, Bash"), scope("Bash(cargo test:*)"), LACK),
    ("broad Bash(node:*) under scratch without Write", agent("Read, Bash"), scope("Bash(node:*)"), LACK),
    ("Write granted then disallowed", agent("Read, Write, Bash", "Write"), scope("Bash(go test:*)"), DENIED),
    ("Write disallowed with tools inherited", agent(None, "Edit, Write"), scope("Bash(go test:*)"), DENIED),
    ("Write disallowed as a YAML list", agent("Read, Write, Bash", "[Write]"), scope("Bash(go test:*)"), DENIED),
    ("Write disallowed in a block list", agent(None, "\n  - Edit\n  - Write"), scope("Bash(go test:*)"), DENIED),
    ("Write disallowed with a specifier", agent("Read, Write, Bash", "Write(/repo/**)"), scope("Bash(go test:*)"), DENIED),
    ("a narrowed Bash(go test -race:*) without Write", agent("Read, Bash"), scope("Bash(go test -race:*)"), LACK),
    ("a narrowed Bash(cargo test --release:*) without Write", agent("Read, Bash"), scope("Bash(cargo test --release:*)"), LACK),
    ("a tool that only contains the substring Write", agent("Read, NotebookWrite, Bash"), scope("Bash(go test:*)"), LACK),
):
    rc, out = run(fixture(agent_fm=fm, agent_body=body))
    check(f"refuses {name}", rc == 1 and AGENT in out and reason in out, out)

for name, fm, body in (
    ("Bash(go test:*) under scratch with Write", agent("Read, Write, Bash"), scope("Bash(go test:*)")),
    ("Bash(go test:*) under scratch with tools inherited", agent(None), scope("Bash(go test:*)")),
    ("Bash(go vet:*) under scratch without Write", agent("Read, Bash"), scope("Bash(go vet:*)")),
    ("Bash(go testjson:*) is not go test", agent("Read, Bash"), scope("Bash(go testjson:*)")),
    ("broad Bash(cargo:*) with no scratch wording", agent("Read, Bash"), scope("Bash(cargo:*)", scratch=False)),
    ("Bash(node:*) under scratch with Write", agent("Read, Write, Bash"), scope("Bash(node:*)")),
    ("cargo test outside Command scope", agent("Read, Bash"),
     "## Command scope\n\n- `Bash(git diff:*)`\n\n## Role\n\n- `Bash(cargo test:*)` under the scratch directory."),
):
    rc, out = run(fixture(agent_fm=fm, agent_body=body))
    check(f"passes {name}", rc == 0, out)

# Only Edit(<path>) is matched against a written file: Write(<path>) is refused
# in every list, whatever its shape; the bare Write and Edit(<path>) pass.
SKILL = "plugins/kodflow-demo/skills/demo/SKILL.md"
NOPE = "which has no effect: write Edit(<path>)"
WHOLE = "it means the whole tool, write Write"
for name, kw, where, why in (
    ("Write(<path>) in a skill's list", dict(skill_fm="allowed-tools:\n- Read\n- Write(docs/**)\n"), SKILL, NOPE),
    ("a quoted Write(<path>) beside its Edit", dict(skill_fm='allowed-tools:\n  - "Edit(a.md)"\n  - "Write(a.md)"\n'), SKILL, NOPE),
    ("Write(<path>) in a skill's one-line list", dict(skill_fm="allowed-tools: Read, Write(~/x/**), Bash(ls:*)\n"), SKILL, NOPE),
    ("Write(<path>) in a skill's disallowed-tools", dict(skill_fm="disallowed-tools: Write(docs/**)\n"), SKILL, NOPE),
    ("Write(<path>) after a command that quotes a parenthesis",
     dict(skill_fm="allowed-tools: Bash(echo '('), Bash(tr -d ')'), Write(docs/**)\n"), SKILL, NOPE),
    ("Write(<path>) in an agent's tools", dict(agent_fm=agent("Read, Write(/tmp/**), Bash")), AGENT, WHOLE),
    ("Write(<path>) in an agent's disallowedTools", dict(agent_fm=agent(None, "[Write(/repo/**)]")), AGENT, WHOLE),
):
    rc, out = run(fixture(**kw))
    check(f"refuses {name}", rc == 1 and where in out and why in out, out)
rc, out = run(fixture(agent_fm=agent("Read, Write(/tmp/**), Bash"), agent_body=scope("Bash(go test:*)")))
check("a Write(<path>) grant still counts as Write", rc == 1 and LACK not in out, out)
rc, out = run(fixture(skill_fm="allowed-tools:\n- Write\n- Edit(docs/**)\n- Bash(ls:*)\n", agent_fm=agent("Read, Write, Bash")))
check("passes the bare Write and Edit(<path>)", rc == 0, out)
for spec in ('printf "Use Write(foo)"', "printf 'a, Write(foo) b'", "echo a, Write(foo)", "echo (Write(foo))"):
    rc, out = run(fixture(skill_fm="allowed-tools:\n- " + json.dumps(f"Bash({spec})") + "\n"))
    check(f"passes a command that only quotes a Write: {spec}", rc == 0, out)
rc, out = run(fixture(agent_fm=agent("'Read, Bash(printf \"a, Write, b\")'"), agent_body=scope("Bash(go test:*)")))
check("a Write named inside a command grants no Write", rc == 1 and LACK in out, out)

# An entry that nothing closes ends the list: no time lost on it, whatever it holds.
sys.path.insert(0, str(GEN.parent))
vf = importlib.import_module("validate-frontmatter")
for text, want in (
    ("Read, Bash(echo it's), Write(a)", [("Read", None), ("Bash", "echo it's"), ("Write", "a")]),
    (r'Bash(echo "a\")" (b) c) Edit', [("Bash", r'echo "a\")" (b) c'), ("Edit", None)]),
    ("Read, Bash(ls, Grep", [("Read", None), ("Bash", None)]),
    ("Bash(echo $((1+(2))) Write)", [("Bash", "echo $((1+(2))) Write")]),
    ("Bash(echo $((1+(2))) # Write(a)), Read", [("Bash", "echo $((1+(2))) # Write(a)"), ("Read", None)]),
    ("Bash(a (b (c) ')') \")\") Edit", [("Bash", "a (b (c) ')') \")\""), ("Edit", None)]),
    ("Bash(a((b)) Write", [("Bash", None)]),
):
    check(f"entries of {text}", vf.tool_entries(text) == want, vf.tool_entries(text))
for name, piece in (("quoted arguments", '"x" '), ("escaped quotes", '\\"'), ("apostrophes", "'"), ("parentheses", "("), ("names", "a(")):
    start = time.perf_counter()
    got = vf.tool_entries("Bash(" + piece * 40000)
    took = time.perf_counter() - start
    check(f"an unclosed entry of 40000 {name} is read at once", got == [("Bash", None)] and took < 2, f"{took:.1f} s, {len(got)} entries")

# An agent told to write a report file needs Write as much as one told to
# write a reproduction.
REPORT = "## Report file and compact return\n\nWrite the JSON to the report file.\n\n## Output\n\nJSON."
for name, fm, reason in (
    ("a Report file section without Write", agent("Read, Bash"), "a Report file section asks for a report file but tools lack Write"),
    ("a Report file section with Write disallowed", agent(None, "[Write]"),
     "a Report file section asks for a report file but disallowedTools removes Write"),
):
    rc, out = run(fixture(agent_fm=fm, agent_body=REPORT))
    check(f"refuses {name}", rc == 1 and AGENT in out and reason in out, out)
for name, fm, body in (
    ("a Report file section with Write", agent("Read, Write, Bash"), REPORT),
    ("a report file mentioned outside a Report file heading", agent("Read, Bash"),
     "## Role\n\nThe caller keeps a report file; this agent returns JSON."),
):
    rc, out = run(fixture(agent_fm=fm, agent_body=body))
    check(f"passes {name}", rc == 0, out)

# The agent keys of current Claude Code: a YAML list for tools, the two newer
# keys, and the three fields a plugin agent ignores.
for name, fm in (
    ("tools as a YAML list", agent("[Read, Grep]")),
    ("omitClaudeMd and autoCompactWindow", agent() + "omitClaudeMd: true\nautoCompactWindow: 100000\n"),
):
    rc, out = run(fixture(agent_fm=fm))
    check(f"passes {name}", rc == 0, out)
for key in ("hooks: {}", "mcpServers: {}", "permissionMode: plan"):
    rc, out = run(fixture(agent_fm=agent() + key + "\n"))
    check(f"refuses {key.split(':')[0]} on a plugin agent", rc == 1 and "ignored on a plugin agent" in out, out)
rc, out = run(fixture(agent_fm=agent("[Read, Bash]"), agent_body=scope("Bash(go test:*)")))
check("a YAML list of tools goes through the scratch-write check", rc == 1 and LACK in out, out)

rc, out = run(pathlib.Path(__file__).resolve().parents[2])
check("this repository passes", rc == 0, out)

print(f"{fails} failure(s)")
sys.exit(1 if fails else 0)
