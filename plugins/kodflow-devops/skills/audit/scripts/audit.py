#!/usr/bin/env python3
"""audit.py: the mechanical checks of /kodflow-devops:audit, read-only.

    audit.py [--dimension NAME]... [--project DIR] [--config-dir DIR]
             [--code-home DIR] [--validate]

Prints ONE JSON object, schema audit/v1:

    {"schema": "audit/v1", "notes": [...],
     "roots": [{"path", "kind", "name", "agents", "skills", "hooks"}],
     "dimensions": [{"name", "status": "scored"|"skipped", "score", "checked",
                     "faults": [{"path", "line", "code", "message", "plugin"}],
                     "counts" (knowledge), "reason" (skipped)}],
     "overall": <int or null>}

Exit 0 with no fault, 1 with faults, 2 on a usage or read error.

It holds only what no other tool checks: the roots that really run (enabled
plugins, ~/.claude, the project, and the folder of Codex when it runs this
script), module links, `plugin:skill` and agent names
that resolve, hook commands that resolve, agent keys the loader ignores,
remotes that embed a credential, the freshness of the knowledge base. The
`plugin` of a root or of a fault is `name@marketplace`: whose it is. Agents and
skills score the share of their files without a fault; the other dimensions
lose fixed points per fault; knowledge loses the share of its old documents. A
dimension with nothing to look at is `skipped` and left out of the average.
`claude plugin validate` (with --validate, for a plugin that has a manifest)
covers that manifest and unreadable files; it does not report unknown agent keys. YAML is not parsed: only
the top-level keys and their scalars are read, and YAML validity is left to
`validate`. A remote's URL is never printed, nor a command's arguments.
"""
import argparse
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
import importlib.util
from urllib.parse import unquote

HERE = os.path.dirname(os.path.abspath(__file__))
DIMENSIONS = ["agents", "skills", "hooks", "mcp", "settings", "security", "knowledge"]

# Points taken off 100 per fault, by code. A code absent from the table costs 10.
PENALTY = {
    "hooks": {"hook-missing": 25, "hook-not-executable": 25, "unreadable": 10},
    "mcp": {"mcp-command-missing": 20, "unreadable": 10},
    "settings": {"settings-parse": 30, "env-not-string": 5},
    "security": {"token-in-remote": 40},
}
MODELS = {"sonnet", "opus", "haiku", "fable", "inherit"}
KNOWN_MD = {"CLAUDE.md", "README.md", "SKILL.md", "INDEX.md", "MEMORY.md", "AGENTS.md", "CHANGELOG.md", "LICENSE.md",
            "REVIEW.md", "CONTRIBUTING.md", "ARCHITECTURE.md"}
SOURCE_KINDS = ("agent", "skill", "command", "workflow")


def load_fields():
    with open(os.path.join(HERE, "..", "data", "agent-fields.json"), encoding="utf-8") as f:
        return json.load(f)


FIELDS = load_fields()


# -- reading ---------------------------------------------------------------

def read_text(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def read_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


KEY_LINE = re.compile(r"^([A-Za-z_][\w-]*)\s*:\s*(.*)$")


def frontmatter(path):
    """(keys, body, body_line, error). keys: name -> {"line", "raw", "items"}.

    Only the top-level keys and their scalars or lists are read; a folded or
    quoted scalar is kept as the raw text of its lines.
    """
    text = read_text(path)
    lines = text.split("\n")
    if not lines or lines[0].rstrip() != "---":
        return {}, text, 1, "no frontmatter on line 1"
    end = next((i for i in range(1, len(lines)) if lines[i].rstrip() == "---"), None)
    if end is None:
        return {}, text, 1, "frontmatter is not closed"
    keys, current = {}, None
    for i in range(1, end):
        line = lines[i]
        m = KEY_LINE.match(line)
        if m:
            current = {"line": i + 1, "raw": m.group(2).strip(), "items": []}
            keys[m.group(1)] = current
        elif current is not None:
            stripped = line.strip()
            if stripped.startswith("- "):
                current["items"].append(stripped[2:].strip().strip("'\""))
            elif stripped:
                current["raw"] = (current["raw"] + " " + stripped).strip()
    for key in keys.values():
        raw = key["raw"]
        if raw.startswith("[") and raw.endswith("]"):
            key["items"] = [x.strip().strip("'\"") for x in raw[1:-1].split(",") if x.strip()]
    return keys, "\n".join(lines[end + 1:]), end + 2, None


QUOTED_SCALAR = re.compile(r"""'((?:[^']|'')*)'|"((?:[^"\\]|\\.)*)\"""")


def scalar(key):
    """The text of a scalar, without its quotes, its block mark or a comment that follows it."""
    raw = key["raw"].strip() if key else ""
    quoted = QUOTED_SCALAR.match(raw)
    if quoted:
        return (quoted[1] or quoted[2] or "").strip()
    if raw[:1] in ("|", ">"):
        return re.sub(r"^[|>][-+0-9]*\s*", "", raw)
    return re.split(r"(?:^|\s)#", raw, maxsplit=1)[0].strip().strip("'\"")


# -- roots -------------------------------------------------------------------

def run(cmd, timeout=30):
    try:
        done = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return None
    return done


def enabled_plugins(config_dir, project):
    """id -> enabled or not, as the settings say it: those of the project win over the user's."""
    state = {}
    for path in (os.path.join(config_dir, "settings.json"), os.path.join(project, ".claude", "settings.json"),
                 os.path.join(project, ".claude", "settings.local.json")):
        try:
            state.update(read_json(path)["enabledPlugins"])
        except (OSError, ValueError, KeyError, TypeError):
            continue
    return state


def plugin_entries(config_dir, project, notes):
    """(installPath, id) of every enabled plugin, an installPath once."""
    entries = None                                          # an empty list is an answer: nothing is enabled
    done = run(["claude", "plugin", "list", "--json"]) if shutil.which("claude") else None
    if done is not None and done.returncode == 0:
        try:
            listed = json.loads(done.stdout)
            entries = [(e.get("installPath"), e.get("id", "")) for e in listed if e.get("enabled", True)]
        except (ValueError, AttributeError, TypeError):
            entries = None
    if entries is None:
        entries = []
        path = os.path.join(config_dir, "plugins", "installed_plugins.json")
        if os.path.isfile(path):
            notes.append("claude plugin list unavailable: installed_plugins.json is read, without the plugins the settings disable")
            state = enabled_plugins(config_dir, project)
            try:
                for pid, installs in (read_json(path).get("plugins") or {}).items():
                    if state.get(pid, True) is not False:
                        entries += [(i.get("installPath"), pid) for i in installs or []]
                    if pid not in state:
                        notes.append("%s: no setting says whether it is enabled, it is counted" % pid)
            except (OSError, ValueError, AttributeError):
                notes.append("installed_plugins.json is unreadable")
    seen, out = set(), []
    for path, pid in entries:
        real = os.path.realpath(path) if path else None
        if real and real not in seen and os.path.isdir(real):
            seen.add(real)
            out.append((real, pid))
    return out


def declared(manifest, key):
    """What a manifest gives for `key`, as a list: paths, and inline objects."""
    value = manifest.get(key)
    if value is None:
        return []
    return value if isinstance(value, list) else [value]


def files_of(base, manifest, key, default):
    """The default file, then what the manifest adds to it: (path, None) or (path of the manifest, inline object)."""
    found = []
    for item in [default, *declared(manifest, key)]:
        if isinstance(item, dict):
            found.append((manifest_file(base), item))
        elif isinstance(item, str) and (path := os.path.normpath(os.path.join(base, item)), None) not in found \
                and os.path.isfile(path) and path.endswith(".json"):
            found.append((path, None))
    return found


def manifest_file(base):
    path = os.path.join(base, ".claude-plugin", "plugin.json")
    return path if os.path.isfile(path) else os.path.join(base, "plugin.json")


def md_files(base, rels, pattern):
    found = []
    for rel in rels:
        path = os.path.normpath(os.path.join(base, rel))
        if os.path.isfile(path):
            found.append(path)
        elif os.path.isdir(path):
            for dirpath, _dirs, files in os.walk(path):
                found += [os.path.join(dirpath, f) for f in files if pattern(f)]
    return sorted(set(found))


def skill_files(base, rels):
    """Each folder of skills, or folder of one skill, that `rels` names."""
    found = []
    for rel in rels:
        folder = os.path.normpath(os.path.join(base, rel))
        if not os.path.isdir(folder):
            continue
        inside = sorted(os.listdir(folder)) if os.access(folder, os.R_OK | os.X_OK) else []
        for path in [os.path.join(folder, d, "SKILL.md") for d in ["", *inside]]:
            if os.path.isfile(path) and path not in found:
                found.append(path)
    return found


def build_root(kind, base, name, manifest=None, plugin_id=None):
    """A plugin manifest replaces the default `agents` folder; it adds to the skills, the hooks and the MCP servers."""
    manifest = manifest or {}
    plugin = kind == "plugin"
    root = {"kind": kind, "path": base, "name": name, "plugin": plugin_id}
    paths = {key: [p for p in declared(manifest, key) if isinstance(p, str)] for key in ("agents", "skills")}
    root["agent_files"] = md_files(base, paths["agents"] or ["agents"], lambda f: f.endswith(".md"))
    root["skill_files"] = skill_files(base, ["skills", *paths["skills"]])
    root["command_files"] = md_files(base, ["commands"], lambda f: f.endswith(".md")) if plugin else []
    root["workflow_files"] = md_files(base, ["workflows"], lambda f: f.endswith(".js")) if plugin else []
    if plugin:
        root["hook_sources"] = files_of(base, manifest, "hooks", "hooks/hooks.json")
        root["mcp_sources"] = files_of(base, manifest, "mcpServers", ".mcp.json")
    else:
        root["settings"] = [p for p in (os.path.join(base, f) for f in ("settings.json", "settings.local.json"))
                            if os.path.isfile(p)]
        root["hook_sources"] = [(p, None) for p in root["settings"]]
    return root


def codex_home():
    """The folder of Codex when this script is the copy installed in it, else None."""
    home = os.path.abspath(os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex"))
    inside = HERE.startswith(home + os.sep) or os.path.realpath(HERE).startswith(os.path.realpath(home) + os.sep)
    return home if inside else None


def find_roots(config_dir, project, notes):
    roots = []
    for base, pid in plugin_entries(config_dir, project, notes):
        manifest = {}
        mpath = manifest_file(base)
        try:
            manifest = read_json(mpath) if os.path.isfile(mpath) else {}
        except (OSError, ValueError):
            notes.append("unreadable manifest: " + mpath)
        name = manifest.get("name") if isinstance(manifest, dict) else None
        roots.append(build_root("plugin", base, name or pid.split("@")[0] or os.path.basename(base),
                                manifest if isinstance(manifest, dict) else {}, pid))
    roots.append(build_root("user", config_dir, "user"))
    pdir = os.path.join(project, ".claude")
    if os.path.realpath(pdir) != os.path.realpath(config_dir):
        roots.append(build_root("project", pdir, "project"))
    codex = codex_home()
    if codex and os.path.realpath(codex) not in map(os.path.realpath, (config_dir, pdir)):
        roots.append(build_root("codex", codex, "codex"))
    return roots


def namespace(roots):
    """The ids `plugin:name` that exist, by kind, and the plugins that were read."""
    known = {k: set() for k in SOURCE_KINDS}
    known["plugins"] = {root["name"] for root in roots if root["kind"] == "plugin"}
    for root in roots:
        if root["kind"] != "plugin":
            continue
        for path in root["agent_files"]:
            try:
                keys = frontmatter(path)[0]
            except (OSError, UnicodeDecodeError):
                continue
            known["agent"].add(root["name"] + ":" + (scalar(keys.get("name")) or os.path.basename(path)[:-3]))
        for path in root["skill_files"]:
            known["skill"].add(root["name"] + ":" + os.path.basename(os.path.dirname(path)))
            try:
                known["skill"].add(root["name"] + ":" + scalar(frontmatter(path)[0].get("name")))
            except (OSError, UnicodeDecodeError):
                continue
        for path in root["command_files"]:
            known["command"].add(root["name"] + ":" + os.path.basename(path)[:-3])
        for path in root["workflow_files"]:
            known["workflow"].add(root["name"] + ":" + os.path.basename(path)[:-3])
    return known


# -- references --------------------------------------------------------------

REF = re.compile(r"(?<![\w:.-])(kodflow-[a-z0-9-]+):([a-z0-9][a-z0-9-]*)")
AGENT_FIELD = re.compile(r"subagent_type[\"'`]*\s*[:=]\s*[\"'`]*$")     # what follows can only be an agent


def dangling_refs(text, line0, known, absent):
    """(line, id, code) of every kodflow `plugin:name` that resolves to nothing. A
    name of a plugin that is not enabled here is counted in `absent`, not judged."""
    out = []
    for n, line in enumerate(text.split("\n")):
        for m in REF.finditer(line):
            ident = m.group(1) + ":" + m.group(2)
            if any(ident in known[k] for k in (["agent"] if AGENT_FIELD.search(line[:m.start()]) else SOURCE_KINDS)):
                continue
            if m.group(1) not in known["plugins"]:
                absent[m.group(1)] = absent.get(m.group(1), 0) + 1
                continue
            as_agent = "subagent_type" in line[:m.start()] or "agent" in line[max(0, m.start() - 12):m.start()].lower()
            out.append((line0 + n, ident, "dangling-agent" if as_agent else "dangling-skill"))
    return out


MD_REF = re.compile(r"`((?:\$\{[^}`\s]+\})?[A-Za-z0-9_./${}-]+\.md)`")
# The variable a plugin hook command reads. It is spelled in two pieces, like the
# folder of a skill, so that these names stay as they are in every copy of the script.
PLUGIN_ROOT_VAR = "CLAUDE_" + "PLUGIN_ROOT"
PLUGIN_PREFIX = "${" + PLUGIN_ROOT_VAR + "}/"
SKILL_PREFIX = "${CLAUDE_" + "SKILL_DIR}/"
CODEX_PREFIX = "${" + "CODEX_HOME:-$HOME/.codex}/"
LOCAL_PREFIX = ("_shared/", "references/", "scripts/", "../", "./", "skills/", PLUGIN_PREFIX, SKILL_PREFIX, CODEX_PREFIX)


MD_LINK = re.compile(r"\[[^\]]*\]\(\s*<?([^)\s>]+)>?(?:\s+[\"'(][^)]*)?\)")
FENCE = re.compile(r"\s*(`{3,}|~{3,})")


def link_targets(line):
    """The relative targets of the Markdown links of a line, without their anchor. Inline code is no link."""
    for m in MD_LINK.finditer(re.sub(r"(`+)(?!`).*?(?<!`)\1(?!`)", "", line)):
        target = unquote(m.group(1).split("#")[0].split("?")[0])
        if target and not re.match(r"[A-Za-z][A-Za-z0-9+.-]*:|/", target):
            yield target


def places(ref, bases, home, root):
    """(folders, path): where `ref` may be. A path that names its root is looked for
    there only, a relative one in `bases`. No folder: it cannot be followed."""
    roots = {PLUGIN_PREFIX: root["path"], SKILL_PREFIX: home, CODEX_PREFIX: root["path"] if root["kind"] == "codex" else None}
    for prefix, base in roots.items():
        if ref.startswith(prefix):
            bases, ref = [base] if base else [], ref[len(prefix):]
            break
    return ([] if re.search(r"[$*<>{}]", ref) else bases), ref


def module_links(path, text, root, home):
    """(dead, bare), each a list of (line, ref) that does not exist. `dead`: a relative
    Markdown link outside a fenced block, or a backticked path with a folder that points
    into the plugin. `home` is the folder of the skill. `bare`: a backticked name without a folder, which may as well be a
    file that the skill writes, or an example."""
    skill_dir = os.path.dirname(path)
    skills_dir = os.path.dirname(skill_dir)

    def gone(ref, bases):
        folders, rel = places(ref, bases, home, root)
        return folders and not any(os.path.exists(os.path.normpath(os.path.join(b, rel))) for b in folders)

    dead, bare, fence = [], [], None
    for n, line in enumerate(text.split("\n")):
        mark = FENCE.match(line)
        if fence is None and mark:
            fence = mark.group(1)
        elif fence is not None and mark and mark.group(1).startswith(fence):
            fence = None
        elif fence is None:
            dead += [(n + 1, target) for target in link_targets(line) if gone(target, [skill_dir, root["path"]])]
        for m in MD_REF.finditer(line):
            ref = m.group(1)
            if ref in KNOWN_MD or "/" in ref and not ref.startswith(LOCAL_PREFIX):
                continue
            if gone(ref, [skill_dir, skills_dir, root["path"]]):
                (dead if "/" in ref else bare).append((n + 1, ref))
    return dead, bare


# -- dimensions ----------------------------------------------------------------

def fault(path, line, code, message):
    return {"path": path, "line": line, "code": code, "message": message}


def check_agents(ctx):
    faults, checked = [], 0
    for root in ctx["roots"]:
        for path in root["agent_files"]:
            checked += 1
            try:
                keys, body, body_line, err = frontmatter(path)
            except (OSError, UnicodeDecodeError) as e:
                faults.append(fault(path, 0, "frontmatter", "unreadable: " + str(e)))
                continue
            if err:
                faults.append(fault(path, 1, "frontmatter", err))
                continue
            name = scalar(keys.get("name"))
            if not name:
                faults.append(fault(path, 1, "frontmatter", "`name` is missing"))
            elif not re.fullmatch(r"[a-z0-9-]+", name):
                faults.append(fault(path, keys["name"]["line"], "frontmatter",
                                    "`name` must be lowercase with hyphens, no colon"))
            if not scalar(keys.get("description")) and not (keys.get("description") or {}).get("items"):
                faults.append(fault(path, 1, "frontmatter", "`description` is missing or empty"))
            for key, info in keys.items():
                if key not in FIELDS["agent_keys"]:
                    why = "is not an agent field" if key in FIELDS["not_agent_fields"] else "is unknown"
                    faults.append(fault(path, info["line"], "unknown-key",
                                        "`%s` %s: the loader ignores it silently" % (key, why)))
                elif root["kind"] == "plugin" and key in FIELDS["ignored_in_plugin"]:
                    faults.append(fault(path, info["line"], "ignored-in-plugin",
                                        "`%s` is ignored on an agent that comes from a plugin" % key))
            model = scalar(keys.get("model"))
            if model and model not in MODELS and not model.startswith("claude-"):
                faults.append(fault(path, keys["model"]["line"], "bad-model", "unknown model `%s`" % model))
            for line, ident, code in dangling_refs(body, body_line, ctx["known"], ctx["absent"]):
                faults.append(fault(path, line, code, "`%s` resolves to nothing" % ident))
    faults += ctx["validated"]["agents"]
    ctx["at_fault"]["agents"] = len({f["path"] for f in faults})
    return faults, checked


def check_skills(ctx):
    """A fault in a supporting file counts against its skill, one in a manifest against that manifest."""
    faults, checked, bad = [], 0, set()
    for root in ctx["roots"]:
        for path in root["skill_files"]:
            checked += 1
            before = len(faults)
            check_skill(ctx, root, path, faults)
            if len(faults) > before:
                bad.add(path)
    counted = {path for root in ctx["roots"] for path in root["skill_files"]}
    for f in ctx["validated"]["skills"]:
        faults.append(f)
        owner = next((s for r in ctx["roots"] for s in r["skill_files"]
                      if f["path"].startswith(os.path.dirname(s) + os.sep)), f["path"])
        checked += owner not in counted
        counted.add(owner)
        bad.add(owner)
    ctx["at_fault"]["skills"] = len(bad)
    return faults, checked


def check_skill(ctx, root, path, faults):
    try:
        keys, body, body_line, err = frontmatter(path)
    except (OSError, UnicodeDecodeError) as e:
        faults.append(fault(path, 0, "frontmatter", "unreadable: " + str(e)))
        return
    if err:
        faults.append(fault(path, 1, "frontmatter", err))
        return
    size = len(" ".join(scalar(keys.get("description")).split())) + len(" ".join(scalar(keys.get("when_to_use")).split()))
    if size > 1536:
        faults.append(fault(path, 1, "description-long",
                            "description and when_to_use hold %d characters, the limit is 1536" % size))
    if body.count("\n") > 500:
        faults.append(fault(path, 1, "skill-long", "%d lines, over the 500 of the guidance" % body.count("\n")))
    if len(body) > 20000:
        faults.append(fault(path, 1, "skill-big",
                            "%d characters: what lies beyond 20000 is cut after a compaction" % len(body)))
    for md in [path] + [os.path.join(d, f) for d, _s, fs in os.walk(os.path.dirname(path))
                        for f in sorted(fs) if f.endswith(".md") and os.path.join(d, f) != path]:
        if md != path and any(md.startswith(os.path.dirname(s) + os.sep) for s in root["skill_files"]
                              if s != path and s.startswith(os.path.dirname(path) + os.sep)):
            continue                                        # another skill, below a skill at the root of its plugin
        try:
            text = body if md == path else read_text(md)
        except (OSError, UnicodeDecodeError):
            continue
        first = body_line if md == path else 1
        for line, ident, code in dangling_refs(text, first, ctx["known"], ctx["absent"]):
            faults.append(fault(md, line, code, "`%s` resolves to nothing" % ident))
        dead, bare = module_links(md, text, root, os.path.dirname(path))
        for line, ref in dead:
            faults.append(fault(md, first + line - 1, "module-link", "`%s` does not exist" % ref))
        ctx["bare"] += ["%s:%d `%s`" % (md, first + line - 1, ref) for line, ref in bare]


def validate(roots, notes):
    """What `claude plugin validate` finds, by dimension: the file at fault says which. A
    plugin without a manifest is described by its marketplace, and is left alone."""
    found = {"agents": [], "skills": [], "hooks": []}
    roots = [r for r in roots if r["kind"] == "plugin" and os.path.isfile(os.path.join(r["path"], ".claude-plugin", "plugin.json"))]
    if roots and not shutil.which("claude"):
        notes.append("claude is not on PATH: no plugin was validated")
        return found
    for root in roots:
        done = run(["claude", "plugin", "validate", "--json", root["path"]], 60)
        try:
            report = json.loads(done.stdout) if done is not None else None
        except ValueError:
            report = None
        if not isinstance(report, dict):
            notes.append("claude plugin validate gave no result for " + root["path"])
            continue
        before = sum(map(len, found.values()))
        for part in [report.get("manifest"), *(report.get("contents") or [])]:
            part = part if isinstance(part, dict) else {}
            path = part.get("file") or manifest_file(root["path"])
            real = os.path.realpath(path)
            if real in map(os.path.realpath, root["agent_files"]) or part.get("type") == "agent":
                name = "agents"
            else:
                name = "hooks" if part.get("type") == "hooks" else "skills"
            for e in part.get("errors") or []:
                found[name].append(fault(path, 0, "plugin-validate", str(e.get("message", e) if isinstance(e, dict) else e)))
        if report.get("success") is False and sum(map(len, found.values())) == before:
            found["skills"].append(fault(manifest_file(root["path"]), 0, "plugin-validate", "validation failed"))
    return found


def hook_line(path, command):
    try:
        for n, line in enumerate(read_text(path).split("\n"), 1):
            if command in line or json.dumps(command)[1:-1] in line:
                return n
    except OSError:
        pass
    return 0


def check_hooks(ctx):
    spec = importlib.util.spec_from_file_location("hook_commands", os.path.join(HERE, "hook_commands.py"))
    hooks = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hooks)
    faults, checked, not_checked = [], 0, 0
    for root in ctx["roots"]:
        for source, inline in root["hook_sources"]:
            os.environ[PLUGIN_ROOT_VAR] = root["path"] if root["kind"] == "plugin" else ""
            os.environ["CLAUDE_PROJECT_DIR"] = ctx["project"]
            if root["kind"] != "plugin":
                os.environ.pop(PLUGIN_ROOT_VAR, None)
            try:
                if inline is not None:
                    entries, malformed = hooks.entries_in(inline.get("hooks", inline))
                else:
                    entries, malformed = hooks.hook_entries(source)
            except (OSError, ValueError, AttributeError) as e:
                if os.path.exists(source):
                    faults.append(fault(source, 0, "unreadable", "hooks cannot be read: " + str(e)))
                continue
            checked += len(entries)
            bad, unread = hooks.judge(entries)
            not_checked += len(unread) + len(malformed)
            for item in bad:
                kind, _, target = item.partition(" ")
                code = "hook-missing" if kind == "MISSING" else "hook-not-executable"
                command = next((e["command"] for e in entries if target in e["command"]), target)
                faults.append(fault(source, hook_line(source, command), code,
                                    "%s: %s" % ("missing" if kind == "MISSING" else "not executable", target)))
    ctx["hooks_not_checked"] = not_checked
    seen = {f["path"] for f in faults if f["code"] == "unreadable"}
    return faults + [f for f in ctx["validated"]["hooks"] if f["path"] not in seen], checked


def expanded(value, plugin, project):
    """A value of an MCP file with its variables replaced, `${NAME:-default}` included, or None when one has no value."""
    def of(m):
        found = {PLUGIN_ROOT_VAR: plugin, "CLAUDE_PROJECT_DIR": project}.get(m[1], os.environ.get(m[1]))
        return found or m[2] or m[0]
    value = re.sub(r"\$\{(\w+)(?::-([^}]*))?\}", of, value)
    return None if "$" in value else os.path.expanduser(value)


def servers_in(data):
    """The servers of an MCP file or of an inline map. Raises ValueError on another shape."""
    if isinstance(data, dict):
        data = data["mcpServers"] if "mcpServers" in data else data.get("servers", {})
    if not isinstance(data, dict):
        raise ValueError("its servers are not an object")
    return data


def check_mcp(ctx):
    faults, checked = [], 0
    sources = [(p, None, "") for p in (os.path.join(ctx["config_dir"], "mcp.json"), os.path.join(ctx["project"], ".mcp.json"))
               if os.path.isfile(p)]
    sources += [(path, inline, r["path"]) for r in ctx["roots"] if r["kind"] == "plugin" for path, inline in r["mcp_sources"]]
    for path, inline, plugin in sources:
        try:
            data = read_json(path) if inline is None else {"mcpServers": inline}
            if plugin and isinstance(data, dict) and not {"mcpServers", "servers"} & set(data):
                data = {"mcpServers": data}                 # a plugin's file may hold the map itself
            servers = servers_in(data)
        except (OSError, ValueError) as e:
            faults.append(fault(path, 0, "unreadable", "cannot be read: " + str(e)))
            continue
        for name, server in servers.items():
            command = server.get("command") if isinstance(server, dict) else None
            if not isinstance(server, dict) or command is not None and not isinstance(command, str):
                faults.append(fault(path, 0, "unreadable", "server `%s` is malformed" % name))
                continue
            if not command:
                checked += 1 if server.get("url") else 0
                continue
            command = expanded(command, plugin, ctx["project"])
            if command is None:
                ctx["notes"].append("mcp: server %s of %s is not followed: read it by hand" % (name, path))
                continue
            checked += 1
            found = os.path.isfile(command) and os.access(command, os.X_OK) if "/" in command else shutil.which(command)
            if not found:
                faults.append(fault(path, 0, "mcp-command-missing",
                                    "server `%s`: `%s` is not an executable on this machine" % (name, command)))
    return faults, checked


def check_settings(ctx):
    faults, checked = [], 0
    for path in [p for r in ctx["roots"] for p in r.get("settings", [])]:
        checked += 1
        try:
            data = read_json(path)
        except (OSError, ValueError) as e:
            faults.append(fault(path, 0, "settings-parse", "does not parse as JSON: " + str(e)))
            continue
        env = data.get("env") if isinstance(data, dict) else None
        for key, value in (env.items() if isinstance(env, dict) else []):
            if not isinstance(value, str):
                faults.append(fault(path, 0, "env-not-string", "`env.%s` is not a string: it is dropped" % key))
    return faults, checked


TOKENISH = re.compile(r"^(gh[pousr]_|glpat-|github_pat_|xox[bp]-)|^[A-Za-z0-9_-]{30,}$")
USERINFO = re.compile(r"^[a-z][a-z0-9+.-]*://([^/@\s]+)@", re.I)


def leaks(url):
    """True when a remote URL carries a credential. The URL itself is never kept."""
    m = USERINFO.match(url.strip())
    if not m:
        return False
    userinfo = m.group(1)
    if ":" in userinfo:
        return not url.lower().startswith("ssh://")
    return bool(TOKENISH.match(userinfo))


def remote_address(key):
    """`remote.origin.pushurl` as `the push address of origin`. A name that may itself hold an address is not printed."""
    name, _, kind = key[len("remote."):].rpartition(".")
    return "the %s address of %s" % ("push" if kind == "pushurl" else "fetch",
                                     name if re.fullmatch(r"[\w./-]{1,40}", name) and not TOKENISH.match(name) else "a remote")


def code_home(explicit, project, notes):
    if explicit:
        return explicit
    if os.environ.get("CLAUDE_CODE_HOME"):
        return os.environ["CLAUDE_CODE_HOME"]
    projects = os.path.expanduser("~/Projects")
    if os.path.isdir(projects):
        return projects
    done = run(["git", "-C", project, "rev-parse", "--path-format=absolute", "--git-common-dir"], 10)
    if done is not None and done.returncode == 0 and done.stdout.strip():
        return os.path.dirname(os.path.dirname(done.stdout.strip()))
    return None


def check_security(ctx):
    home = ctx["code_home"]
    if not home or not os.path.isdir(home):
        ctx["notes"].append("security: no code home found, the remote check is skipped")
        return None
    repos = []
    for first in sorted(os.listdir(home)):
        p1 = os.path.join(home, first)
        if not os.path.isdir(p1) or first.startswith("."):
            continue
        if os.path.exists(os.path.join(p1, ".git")):
            repos.append(p1)
            continue
        try:
            inside = sorted(os.listdir(p1))
        except OSError as e:
            ctx["notes"].append("security: %s cannot be listed (%s)" % (p1, e.strerror))
            continue
        for second in inside:
            p2 = os.path.join(p1, second)
            if os.path.isdir(p2) and os.path.exists(os.path.join(p2, ".git")):
                repos.append(p2)
    faults, read = [], 0
    for repo in repos:
        done = run(["git", "-C", repo, "config", "-z", "--get-regexp", r"^remote\..*\.(push)?url$"], 10)
        if done is None or done.returncode not in (0, 1):   # 1: no remote
            ctx["notes"].append("security: the remotes of %s cannot be read, not checked" % repo)
            continue
        read += 1
        found = [key for key, _, url in (item.partition("\n") for item in done.stdout.split("\0")) if leaks(url)]
        if found:
            faults.append(fault(repo, 0, "token-in-remote", "a credential is embedded in %s: rotate it, then use a "
                                "credential helper" % ", ".join(map(remote_address, found))))
    ctx["notes"].append("security: scanned %s, %d repositories" % (home, read))
    return faults, read


def status_of(doc):
    """fresh up to the time to live of the document, stale up to twice that, then expired: today, not when it was indexed."""
    try:
        age = (datetime.date.today() - datetime.date.fromisoformat(str(doc["verified"]))).days
        ttl = int(doc["ttl_days"])
    except (KeyError, TypeError, ValueError):
        return doc.get("status") if doc.get("status") in ("fresh", "stale") else "expired"
    return "fresh" if age <= ttl else "stale" if age <= 2 * ttl else "expired"


def check_knowledge(ctx):
    docs_dir = os.path.join(ctx["config_dir"], "docs")
    index = os.path.join(docs_dir, "INDEX.json")
    if not os.path.isfile(index):
        return None
    try:
        data = read_json(index)
        docs = data.get("documents") if isinstance(data, dict) else None
        if not isinstance(docs, list) or not all(isinstance(d, dict) for d in docs):
            raise ValueError("`documents` is not a list of objects")
    except (OSError, ValueError) as e:
        return [fault(index, 0, "unreadable", "cannot be read: " + str(e))], 0
    faults, counts = [], {"fresh": 0, "stale": 0, "expired": 0}
    for doc in docs:
        status = status_of(doc)
        counts[status] += 1
        if status == "expired":
            faults.append(fault(os.path.join(docs_dir, str(doc.get("path", ""))), 0, "expired",
                                "expired: refresh it with /kodflow-workflow:search --refresh <topic>"))
    newest = 0
    for d, _s, files in os.walk(docs_dir):
        for f in files:
            if f.endswith(".md") and f not in ("INDEX.md", "README.md") and os.path.isfile(os.path.join(d, f)):
                newest = max(newest, os.path.getmtime(os.path.join(d, f)))
    if newest > os.path.getmtime(index):
        faults.append(fault(index, 0, "index-stale", "older than its newest source document"))
    ctx["counts"] = counts
    return faults, len(docs)


CHECKS = {"agents": check_agents, "skills": check_skills, "hooks": check_hooks, "mcp": check_mcp,
          "settings": check_settings, "security": check_security, "knowledge": check_knowledge}


def score(name, faults, checked, ctx):
    if name == "knowledge":
        if not ctx.get("counts"):
            return 0
        total = max(checked, 1)
        stale = ctx["counts"]["stale"] * 100.0 / total
        expired = ctx["counts"]["expired"] * 100.0 / total
        value = 100 - stale / 2 - expired - (10 if any(f["code"] == "index-stale" for f in faults) else 0)
        return max(0, int(round(value)))
    if name in ctx["at_fault"]:
        return max(0, 100 * (checked - ctx["at_fault"][name]) // max(checked, 1))
    return max(0, 100 - sum(PENALTY[name].get(f["code"], 10) for f in faults))


def main(argv):
    parser = argparse.ArgumentParser(prog="audit.py", description=__doc__.split("\n")[1])
    parser.add_argument("--dimension", action="append", choices=DIMENSIONS, help="repeatable; default all")
    parser.add_argument("--project", default=None, help="default: the repository of the current folder, else that folder")
    parser.add_argument("--config-dir", default=os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"))
    parser.add_argument("--code-home", default=None)
    parser.add_argument("--validate", action="store_true", help="also run `claude plugin validate` per plugin")
    args = parser.parse_args(argv)
    if args.project is None:
        top = run(["git", "rev-parse", "--show-toplevel"], 10)
        args.project = top.stdout.strip() if top is not None and top.returncode == 0 and top.stdout.strip() else os.getcwd()
    if not os.path.isdir(args.project):
        print("audit.py: --project %s is not a directory" % args.project, file=sys.stderr)
        return 2
    notes = []
    config_dir = os.path.abspath(args.config_dir)
    project = os.path.abspath(args.project)
    roots = find_roots(config_dir, project, notes)
    ctx = {"roots": roots, "known": namespace(roots), "config_dir": config_dir, "project": project,
           "notes": notes, "at_fault": {}, "absent": {}, "bare": [], "code_home": code_home(args.code_home, project, notes)}
    wanted = args.dimension or DIMENSIONS
    ctx["validated"] = validate(roots, notes) if args.validate and {"agents", "skills", "hooks"} & set(wanted) \
        else {"agents": [], "skills": [], "hooks": []}
    dimensions = []
    for name in DIMENSIONS:
        if name not in wanted:
            continue
        reason = "nothing found"
        try:
            result = CHECKS[name](ctx)
        except Exception as e:                              # one dimension must not take the others with it
            result, reason = None, "the check stopped: %s: %s" % (type(e).__name__, e)
            notes.append("%s: %s" % (name, reason))
        if result is None or (result[1] == 0 and not result[0]):
            dimensions.append({"name": name, "status": "skipped", "score": None, "checked": 0, "faults": [],
                               "reason": reason})
            continue
        faults, checked = result
        for f in faults:
            f["plugin"] = next((r["plugin"] for r in roots if r["plugin"] and f["path"].startswith(r["path"] + os.sep)), None)
        dimensions.append({"name": name, "status": "scored", "score": score(name, faults, checked, ctx),
                           "checked": checked, "faults": faults})
        if name == "knowledge":
            dimensions[-1]["counts"] = ctx.get("counts")
    scored = [d["score"] for d in dimensions if d["status"] == "scored"]
    if ctx.get("hooks_not_checked"):
        notes.append("hooks: %d command(s) are not followed by this reader: read them by hand" % ctx["hooks_not_checked"])
    if ctx["bare"]:
        notes.append("skills: bare file names that resolve to nothing, no point lost (a file the skill writes, "
                     "an example, or a dead name): " + ", ".join(ctx["bare"]))
    for name, count in sorted(ctx["absent"].items()):
        notes.append("%s is not enabled here: %d reference(s) to it are not checked" % (name, count))
    out = {
        "schema": "audit/v1",
        "notes": notes,
        "roots": [{"path": r["path"], "kind": r["kind"], "name": r["name"], "plugin": r["plugin"], "agents": len(r["agent_files"]),
                   "skills": len(r["skill_files"]), "hooks": len(r["hook_sources"])} for r in roots],
        "dimensions": dimensions,
        "overall": int(round(sum(scored) / len(scored))) if scored else None,
    }
    print(json.dumps(out, indent=2))
    return 1 if any(d["faults"] for d in dimensions) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
