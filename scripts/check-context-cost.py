#!/usr/bin/env python3
"""What this marketplace costs a session, and whether its skills name each other right.

The cost checks: an agent with no `model` or `effort`
pinned runs at whatever the user set their session to — `xhigh` included — on
every spawn, and a skill with no `effort` likewise, while a skill that names a
model switches the whole conversation to it, uncached, unless it forks; a
description is loaded into every session whether the skill is used or not; a
memory block copied out of the harness is paid for twice; a bare cross-plugin
reference silently resolves to a same-named user-local copy.

The hand-off checks: a `Skill()` call that names no plugin, one of the seven
names the host keeps for its own commands left bare where it is typed or listed,
a `$1` the host replaces in a skill body, a chain that reaches /challenge or
/refine without a plan, an `@../` line that includes nothing, and a file a skill
names or ships that nobody can find.

Every finding is a warning until its check is opted in, once the tree is clean
for it: a gate that starts red becomes noise people route around.

    python3 scripts/check-context-cost.py [root]
    COST_CHECKS_STRICT=model_effort,skill_size python3 scripts/check-context-cost.py .
    COST_CHECKS_STRICT=all python3 scripts/check-context-cost.py .
"""
import datetime, os, pathlib, re, sys

CHECKS = ("model_effort", "description_budget", "skill_size", "memory_block", "plugin_prefix",
          "skill_call", "typed_name", "placeholder", "chain_order", "dead_include", "missing_file")

DESCRIPTION_BUDGET = 350
# The body alone: the front matter is not part of what a compaction keeps
SKILL_SIZE_BUDGET = 14_000

# The harness injects its own persistent-memory instructions into every
# session. A file that repeats them pays for the same paragraph twice, so the
# marker is the wording rather than an exact string — the harness rephrases it
# between versions and a literal would stop matching without anyone noticing.
MEMORY_BLOCK = re.compile(r"persistent,?\s+file-based memory|file-based memory (?:system|at)", re.I)

# path relative to the root -> "YYYY-MM-DD: why, and whether a reduction is planned".
# The date is the point: an exemption with no date is permanent wearing a
# temporary face. An entry that is stale — file gone, or already under budget —
# is itself a finding, so the list cannot outlive the reasons in it.
SKILL_SIZE_ALLOWLIST: dict[str, str] = {}

ALLOWLIST_REASON = re.compile(r"^(\d{4}-\d{2}-\d{2}): \S")

FRONTMATTER = re.compile(r"\A---\n(.*?)\n---\n", re.DOTALL)
INLINE_CODE = re.compile(r"`([^`\n]+)`")
IDENT = re.compile(r"^/?([a-z0-9][a-z0-9-]*)$")
PREFIXED = re.compile(r"^/?([a-z0-9][a-z0-9-]*):([a-z0-9][a-z0-9-]*)$")

# The names the host keeps for its own commands, and the plugin each skill is in
HOST_NAMES = {"project": "kodflow-workflow", "plan": "kodflow-workflow", "recap": "kodflow-workflow",
              "review": "kodflow-review", "debug": "kodflow-review",
              "usage": "kodflow-devops", "update": "kodflow-devops"}
# `/plan`, not `x:plan`, `docs/plan`, `~/plan`, `<dir>/plan`, `*/plan`,
# `/plan/x`, `/plan-b` nor `/plan.md`; an arrow may touch it (`->/plan`)
BARE_HOST_NAME = re.compile(r"(?<![\w:/.}~*-])(?<![^=-]>)/(" + "|".join(HOST_NAMES) + r")(?![\w/-]|\.\w)")
# What precedes text the user types or copies from. typed_lines says how far it goes.
TYPED_LABEL = re.compile(r"^\W*(?:Usage|Chain|Workflow)\**:|^[\s*>-]*Next(?: steps?)?\b\**\s*(?=[:→/`-]|$)"
                         r"|\bNext(?: steps?)?\**:|\bSuggested next(?: steps?)?\b"
                         r"|\b(?:Run|Print)\**:|\b[Ss]uggest\b")
LIST_ITEM = re.compile(r"\s*(?:[-*+>]|\d+[.)])\s")
# The marker of a fenced block, and what follows it. No backtick may follow
# backticks: "```x```" is inline code.
FENCE = re.compile(r"\s*(`{3,}(?=[^`]*$)|~{3,})(.*)")
SESSION_TEXT = "plugins/kodflow-hooks/hooks/scripts/on-session.sh"

# Skill(skill="x"), Skill(skill: x), Skill({"skill": "x"}) and Skill("x"). A
# parenthesis before the name counts only inside quotes, which may be escaped
# (a shell or TypeScript string). `Skill(x)` is a permission rule, not a call.
SKILL_CALL = re.compile(r"""
    \bSkill\(\s*\{?\s*
    (?: (?: \\?"[^"]*" | \\?'[^']*' | [^()"'\\] | \\(?!["']) )*?
        (?: (?P<k>\\?["'])skill(?P=k) | (?<![\w-])skill ) \s*[=:]\s*
        (?: (?P<bare>/?[A-Za-z0-9][\w-]*)(?=\s*[,)}]) | \\?["'](?P<named>[^"'\\]*)\\?["'] )
    | \\?["'](?P<first>[^"'\\]*)\\?["'] )""", re.X)
SKILL_NAME = re.compile(r"^/?[A-Za-z0-9][\w-]*$")

DIGIT_PLACEHOLDER = re.compile(r"(\\*)\$(\d+)")

ARROW = re.compile(r"→|▶|-+>")
COMMAND = re.compile(r"(?<![\w:/.}-])/(?:[a-z0-9-]+:)?([a-z][a-z0-9-]*)(?![\w/:-])")
BEFORE_A_PLAN = {"project", "warmup", "search", "feature", "fix", "debug"}
AFTER_A_PLAN = {"challenge", "refine"}

# What may lie between two alternatives, and what a command carries with it
EITHER = re.compile(r"[\s`*]*(?:,?\s*\bor\b|[|/,])[\s`*]*")
OPERAND = re.compile(r"\([^()]*\)|<[^<>]*>|\[[^\[\]]*\]|\"[^\"]*\"")
IN_TURN = re.compile(r"\bthen\b")
TOGETHER = re.compile(r"\band\b|\+")
EDGES = " \t`*()\"'.,;:─-│├└|"

DEAD_INCLUDE = re.compile(rf"(?:{LIST_ITEM.pattern})?\s*(@\.{{1,2}}/\S*)")

FILE_NAME = re.compile(r"^[\w./@+-]+\.(?:sh|py|bats|tsv|json)$")
# Names a skill may write though this repository has no such file -> why
MISSING_FILE_ALLOWLIST: dict[str, str] = {
    name: why for why, names in {
        "the host's own configuration": "settings.json settings.local.json .mcp.json mcp.json",
        "the user's knowledge base and its index tool": "INDEX.json reindex.py",
        "written by the hooks in the session's folder": "docs.json tasks.json agents.json worktrees.json",
        "written by /hunt in its state folder": "scope.json status.json active.json",
        "written by a run in its scratch folder": "_table.tsv precedents.tsv sources.json run.json",
        "in the target project": "package.json tsconfig.json flow-policy.json sampling.json rig-map.json",
        "in the devcontainer /update works on":
            "devcontainer.json devcontainer.local.json devcontainer-feature.json",
        "retired hooks /audit looks for": "git-guard.sh rtk-rewrite.sh log.sh session-init.sh",
        "an example in prose": "x.sh lab-vault-from-zero.sh",
    }.items() for name in names.split()
}

# Copies of kodflow-workflow's _shared (CI holds them equal), generated
# projections of the skills, and tests: a finding there is one of its source,
# or a fixture.
NOT_READ = re.compile(r"^plugins/(?:kodflow-(?:review|devops)/skills/_shared/|[^/]+/tests/"
                      r"|[^/]+/io\.github\.kodflow/projections/)")


def frontmatter(text):
    m = FRONTMATTER.match(text)
    return m.group(1) if m else ""


def body(text):
    """What follows the front matter: the part of a SKILL.md a session reads."""
    return FRONTMATTER.sub("", text, count=1)


def scalar(fm, key):
    """Read one top-level frontmatter scalar, wrapped lines included.

    Not YAML — this script stays dependency-free so it can run before anything
    is installed. It only has to be right about the wrapping: descriptions in
    this tree routinely continue on indented lines, and reading the first line
    alone measures a 90-character budget against a 900-character description.

    Returns None when the key is absent, which is a different fact from "".
    """
    out, collecting = None, False
    for line in fm.split("\n"):
        if collecting:
            if line[:1] in (" ", "\t"):
                out.append(line.strip())
                continue
            break
        if m := re.match(rf"^{re.escape(key)}:(.*)$", line):
            out, collecting = [m.group(1).strip()], True
    if out is None:
        return None
    value = " ".join(p for p in out if p).strip()
    if value[:1] in ("|", ">"):           # block scalar: the indicator is not content
        value = value[1:].lstrip("-+ ").strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        value = value[1:-1]
    return value


def pinned(fm, key):
    """Whether the key carries a real value, not merely a line.

    `effort:` with nothing after it, `effort: null`, `effort: ~` and a value
    that is only a trailing comment are all the key present and unset — which
    is the emptiest way of pinning nothing, and precisely what this check
    exists to catch. Proving the line is there proves nothing.

    The comment is stripped after `scalar` has already unquoted, so a value of
    literally `"#1"` would read as empty; no model or effort is spelt that way.
    """
    value = scalar(fm, key)
    if value is None:
        return False
    value = re.sub(r"(?:^|\s)#.*$", "", value).strip()
    return value != "" and value.lower() not in ("null", "~")


def dated(reason):
    """Whether an allowlist entry opens with a real calendar date and a reason.

    The shape is not the point, the date is: `2026-13-45` matches the pattern
    and names no day, so an entry carrying it would look reviewed while being
    exactly the undated exemption the format exists to forbid.
    """
    if not (m := ALLOWLIST_REASON.match(reason)):
        return False
    try:
        datetime.date.fromisoformat(m.group(1))
    except ValueError:
        return False
    return True


def code_tokens(text):
    """Yield the backticked tokens that can be a skill or an agent reference.

    Backticks are this tree's convention for naming one, and scoping to them is
    what keeps `commit`, `update` and `fix` in prose out of the results. Two
    shapes inside them count: a span that is nothing but the name
    (`developer-specialist-go`) and a slash invocation (`/plan`, `/review --loop`).
    A name sitting among other words is a shell command — `git bisect` and
    `make lint` do not reference the `git` and `lint` skills, and counting them
    buried the thirty real findings under a hundred that were not.
    """
    for m in INLINE_CODE.finditer(text):
        span = m.group(1).strip()
        for t in re.finditer(r"\S+", span):
            token = t.group(0).strip(".,;:!?()[]{}\"'")
            if token.startswith("/") or token == span:
                yield token


def collect(root):
    """Inventory the catalogue: agent files, skill files, and name -> owning plugins."""
    agents, skills, owners = [], [], {}
    for plugin in sorted((root / "plugins").glob("*/")):
        pname = plugin.name
        for f in sorted(plugin.glob("agents/*.md")):
            agents.append((pname, f))
            owners.setdefault(f.stem, set()).add(pname)
        for f in sorted(plugin.glob("skills/*/SKILL.md")):
            skills.append((pname, f))
            owners.setdefault(f.parent.name, set()).add(pname)
    return agents, skills, owners


def line_of(text, pos):
    return text.count("\n", 0, pos) + 1


def product_texts(root, *suffixes):
    """The plugins' files with one of these suffixes, as (path, text)."""
    for f in sorted((root / "plugins").rglob("*")):
        if f.suffix in suffixes and f.is_file() and not NOT_READ.match(f.relative_to(root).as_posix()):
            yield f, f.read_text(encoding="utf-8")


def typed_lines(text):
    """Yield (line number, the part of the line the user is told to type).

    After a label that ends its line: the lines below it up to a blank one, or
    the whole fenced block, or the list, blank lines between its items
    included, that opens there, with the fenced blocks indented under them.
    After a label with text: the lines indented deeper than it.
    A fenced block ends at a line of its own marker, at least as long and alone.
    """
    fence, nested, block, indent, above = "", False, None, 0, ""
    for n, line in enumerate(text.split("\n"), 1):
        blank, depth = not line.strip(), len(line) - len(line.lstrip())
        mark = FENCE.match(line)
        if mark and (not fence or mark[1].startswith(fence) and not mark[2].strip()):
            fence = "" if fence else mark[1]
            if nested or fence and block == "list" and depth > indent:
                nested, line = bool(fence), ""              # the list goes on after it
            else:
                block = "fence" if fence and block == "waiting" else None
        elif nested:
            yield n, line
        elif m := TYPED_LABEL.search(line):
            rest = line[m.end():]
            block, indent = ("under" if rest.strip(" :*`") else "waiting"), depth
            yield n, rest
        elif block == "waiting" and not blank:
            # A blank line, then plain prose: the label announced nothing here
            item = LIST_ITEM.match(line)
            if above.strip() or depth or item:
                block, indent = ("list" if item else "lines"), depth
                yield n, line
            else:
                block = None
        elif block == "under" and (blank or depth <= indent) or block == "lines" and blank:
            block = None
        elif block == "list" and not blank and not above.strip() and depth <= indent and not LIST_ITEM.match(line):
            block = None
        elif block:
            yield n, line
        above = line


def steps(segment):
    """The skills one segment between two arrows passes through, in order: a
    list of (what joins it to the one before, the skills).

    Alternatives, "/challenge (arguable) or /refine", are one step. Bare words
    count only when they are the whole segment, prose around an arrow being
    common.
    """
    out, end = [], 0
    for m in COMMAND.finditer(segment):
        between = OPERAND.sub("", segment[end:m.start()])
        if out and EITHER.fullmatch(between):
            out[-1][1].add(m.group(1))
        else:
            out.append((between, {m.group(1)}))
        end = m.end()
    if not out:
        words = re.split(r"\s+or\s+|\s*[|/,]\s*", segment.strip(EDGES))
        if all(re.fullmatch(r"[a-z][a-z0-9-]*", w) for w in words):
            out = [("", set(words))]
    return out


def chain_faults(text):
    """Yield (line number, message) for each hand-off that skips or doubles the plan's debate.

    A line that starts with an arrow goes on from the line above it, and one
    that ends with an arrow goes on below. Each cell of a table row is a chain
    of its own.
    """
    both = "/challenge and /refine follow one another: a plan goes to one of them"
    above, open_end = "", None
    for n, line in enumerate(text.split("\n"), 1):
        row = line.strip()
        if len(row) > 1 and row[0] == row[-1] == "|":
            chains, above, open_end = [ARROW.split(c) for c in re.split(r"(?<!\\)\|", row)], "", None
        else:
            parts = ARROW.split(line)
            starts = len(parts) > 1 and not parts[0].strip(EDGES)
            if open_end is not None and row:
                parts = [open_end, *(parts[1:] if starts else parts)]
            elif starts:
                parts[0] = above
            ends = len(parts) > 1 and not parts[-1].strip(EDGES)
            above, open_end = ("", parts[-2]) if ends else (parts[-1], None)
            chains = [parts]
        for parts in chains:
            if len(parts) < 2:
                continue
            passed = [steps(p) for p in parts]
            for a, b in zip(passed, passed[1:]):
                tail, head = a[-1][1] if a else set(), b[0][1] if b else set()
                if head and head <= AFTER_A_PLAN and tail and tail <= BEFORE_A_PLAN:
                    yield n, f"/{min(tail)} leads to /{min(head)} with no plan in between"
                elif head & AFTER_A_PLAN and tail & AFTER_A_PLAN and head != tail:
                    yield n, both
            for i, segment in enumerate(passed):
                for (_, x), (joint, y) in zip(segment, segment[1:]):
                    if x != y and x <= AFTER_A_PLAN and y <= AFTER_A_PLAN and \
                            (IN_TURN.search(joint) or i and TOGETHER.search(joint)):
                        yield n, both


def names_file(text, rel):
    """Whether a SKILL.md names a supporting file: by its path or its name, or
    by a pattern in angle brackets (`adapters/<lang>.md`)."""
    if re.search(rf"(?<![\w.-]){re.escape(rel.name)}", text):
        return True
    for pattern in re.findall(r"[\w./-]*<[^<>\s]+>[\w./<>-]*", text):
        regex = "".join(r"[^/]+" if p.startswith("<") else re.escape(p)
                        for p in re.split(r"(<[^<>]+>)", pattern))
        if re.search(r"\w", re.sub(r"<[^<>]+>", "", pattern)) and \
                re.fullmatch(rf"(?:.*/)?{regex}", rel.as_posix()):
            return True
    return False


def handoffs(root, owners, add):
    """The checks on how skills name each other, their files and their arguments."""
    for f, text in product_texts(root, ".md", ".sh", ".ts"):
        for m in SKILL_CALL.finditer(text):
            called = m["bare"] or m["named"] or m["first"] or ""
            name = called.lstrip("/")
            # Another name is the host's own skill (`code-review`), rightly bare
            owner = "/".join(sorted(owners.get(name, ()))) or HOST_NAMES.get(name)
            if SKILL_NAME.match(called) and owner:
                add("skill_call", f, f"line {line_of(text, m.start())}: Skill(skill=\"{called}\") names no "
                                     f"plugin — write \"{owner}:{name}\"")
        for n, why in chain_faults(text):
            add("chain_order", f, f"line {n}: {why}")
        if f.relative_to(root).as_posix() == SESSION_TEXT:
            typed = [(n, l) for n, l in enumerate(text.split("\n"), 1) if not l.lstrip().startswith("#")]
        else:
            typed = typed_lines(text) if f.suffix == ".md" else []
        for n, line in typed:
            for name in dict.fromkeys(BARE_HOST_NAME.findall(line.replace("**", ""))):
                add("typed_name", f, f"line {n}: `/{name}` opens the host's own command — "
                                     f"write `/{HOST_NAMES[name]}:{name}`")

    known = {f.name for top in ("plugins", "scripts", "mcp") for f in (root / top).rglob("*") if f.is_file()}
    for f, text in product_texts(root, ".md"):
        if "skills" not in f.relative_to(root).parts:
            continue
        seen = set()
        for n, line in enumerate(text.split("\n"), 1):
            if m := DEAD_INCLUDE.match(line):
                add("dead_include", f, f"line {n}: `{m.group(1)}` includes nothing — say when to read the file")
            for span in INLINE_CODE.findall(line):
                for token in span.split():
                    token = token.lstrip(",;:!?()[]\"'").rstrip(".,;:!?()[]\"'")
                    name = pathlib.PurePosixPath(token).name
                    if FILE_NAME.match(token) and not token.startswith(("/", ".devcontainer/")) \
                            and name not in known and name not in MISSING_FILE_ALLOWLIST and token not in seen:
                        seen.add(token)
                        add("missing_file", f, f"line {n}: `{token}` exists nowhere in this repository")


def check(root):
    """Return (findings, agent count, skill count). Pure: no printing, no exit."""
    root = pathlib.Path(root)
    found, agents, skills, owners = [], *collect(root)

    def add(name, path, msg):
        found.append((name, str(path.relative_to(root)), msg))

    for kind, files in (("agents", agents), ("skills", skills)):
        for _, f in files:
            text = f.read_text(encoding="utf-8")
            fm = frontmatter(text)
            if kind == "agents" and not (pinned(fm, "model") and pinned(fm, "effort")):
                missing = [k for k in ("model", "effort") if not pinned(fm, k)]
                add("model_effort", f, f"no {' and no '.join(missing)} pinned — inherits the "
                                       f"session's setting, at the session's price, on every spawn")
            if kind == "skills":
                if not pinned(fm, "effort"):
                    add("model_effort", f, "no effort pinned — the skill runs at the session's "
                                           "effort, xhigh included")
                model = (scalar(fm, "model") or "").strip().lower()
                forked = (scalar(fm, "context") or "").strip().lower() == "fork"
                if pinned(fm, "model") and model != "inherit" and not forked:
                    add("model_effort", f, f"model: {model} switches the main conversation and "
                                           f"re-reads it uncached — pin `model: inherit`, or fork")
            desc = scalar(fm, "description")
            if desc is None:
                add("description_budget", f, "no description: in the frontmatter")
            else:
                if len(desc) > DESCRIPTION_BUDGET:
                    add("description_budget", f,
                        f"description is {len(desc)} characters (budget {DESCRIPTION_BUDGET}), "
                        f"and every session loads it whether the skill runs or not")
                if "<example>" in desc:
                    add("description_budget", f, "description carries an <example> block")
            if MEMORY_BLOCK.search(text):
                add("memory_block", f, "repeats the harness's persistent-memory instructions, "
                                       "which the harness already injects")

    for _, f in skills:
        rel = str(f.relative_to(root))
        text = f.read_text(encoding="utf-8")
        size = len(body(text))
        if size > SKILL_SIZE_BUDGET and rel not in SKILL_SIZE_ALLOWLIST:
            add("skill_size", f, f"{size} characters without the front matter (budget {SKILL_SIZE_BUDGET}): "
                                 f"rules past the limit are lost after a compaction: move them up first")

        # Every session loads these two, and the names in them are what gets typed
        for key in ("description", "when_to_use"):
            for name in dict.fromkeys(BARE_HOST_NAME.findall(scalar(frontmatter(text), key) or "")):
                add("typed_name", f, f"{key}: `/{name}` opens the host's own command — "
                                     f"write `{HOST_NAMES[name]}:{name}`")

        # The host replaces $0, $1... by the words of the request. A skill that
        # declares its arguments means it; elsewhere it is an awk field or a
        # shell parameter that reaches Claude changed.
        found_digits = [(len(m.group(1)), m.group(2), line_of(text, len(text) - len(body(text)) + m.start()))
                        for m in DIGIT_PLACEHOLDER.finditer(body(text))]
        meant = pinned(frontmatter(text), "arguments") or re.search(r"^arguments:\s*\n\s*-", frontmatter(text), re.M)
        for slashes, digit, n in found_digits:
            if slashes != 1 and not meant:
                add("placeholder", f, f"line {n}: `${digit}` is replaced by a word of the request — "
                                      f"write `\\${digit}`")

        for extra in sorted(f.parent.rglob("*.md")):
            if extra != f and not names_file(body(text), extra.relative_to(f.parent)):
                add("missing_file", f, f"never names its file {extra.relative_to(f.parent).as_posix()}, "
                                       f"which nothing then opens")

    for rel, reason in sorted(SKILL_SIZE_ALLOWLIST.items()):
        path = root / rel
        if not dated(reason):
            found.append(("skill_size", rel, "allowlisted without a 'YYYY-MM-DD: reason' entry"))
        elif not path.is_file():
            found.append(("skill_size", rel, "allowlisted but the file is gone"))
        elif len(body(path.read_text(encoding="utf-8"))) <= SKILL_SIZE_BUDGET:
            found.append(("skill_size", rel, "allowlisted but already under budget — drop the entry"))

    handoffs(root, owners, add)

    # A bare `debug` in a kodflow-workflow skill resolves to whatever `debug`
    # the user happens to have installed, which is how a session silently runs
    # someone else's skill. Only the owning plugin may write the name bare.
    # Agent bodies are read into a session the same way and name each other the
    # same way, so the rule that only covered skills left half the tree unread.
    for pname, f in agents + skills:
        text, seen = f.read_text(encoding="utf-8"), set()
        for token in code_tokens(text):
            if m := PREFIXED.match(token):
                prefix, name = m.groups()
                if name in owners and prefix not in owners[name] and token not in seen:
                    seen.add(token)
                    add("plugin_prefix", f, f"`{token}` names {name}, owned by "
                                            f"{'/'.join(sorted(owners[name]))}, not {prefix}")
                continue
            if not (m := IDENT.match(token)):
                continue
            name = m.group(1)
            if name not in owners or pname in owners[name] or token in seen:
                continue
            seen.add(token)
            owner = sorted(owners[name])[0]
            add("plugin_prefix", f, f"`{token}` is bare — {name} belongs to "
                                    f"{'/'.join(sorted(owners[name]))}, write `{owner}:{name}`")

    return found, len(agents), len(skills)


def description_total(root):
    """Characters every session loads: the skills' description and when_to_use, the agents' description."""
    agents, skills, _ = collect(pathlib.Path(root))
    size = lambda files, *keys: sum(len(scalar(frontmatter(f.read_text(encoding="utf-8")), k) or "")
                                    for _, f in files for k in keys)
    return size(skills, "description", "when_to_use"), size(agents, "description")


def main(root="."):
    strict = {c.strip() for c in os.environ.get("COST_CHECKS_STRICT", "").split(",") if c.strip()}
    if unknown := sorted(strict - set(CHECKS) - {"all"}):
        sys.exit(f"COST_CHECKS_STRICT: unknown check(s) {unknown}, known: {list(CHECKS)} or 'all'")
    hard = set(CHECKS) if "all" in strict else strict

    found, n_a, n_s = check(root)
    print(f"context cost: {n_a} agents · {n_s} skills checked")
    of_skills, of_agents = description_total(root)
    print(f"descriptions: {of_skills + of_agents} characters "
          f"({of_skills} in skills with when_to_use, {of_agents} in agents)")
    for name in CHECKS:
        hits = [(p, m) for c, p, m in found if c == name]
        if not hits:
            continue
        print(f"  [{'FAIL' if name in hard else 'warn'}] {name}: {len(hits)}")
        for p, m in hits:
            print(f"    {p}: {m}")
    if blocking := [c for c, _, _ in found if c in hard]:
        print(f"CONTEXT COST CHECKS FAILED ({len(blocking)} finding(s) in {sorted(hard)})")
        return 1
    print(f"{len(found)} warning(s)" if found else "no findings")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "."))
