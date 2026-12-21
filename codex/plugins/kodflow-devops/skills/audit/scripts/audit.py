#!/usr/bin/env python3
"""audit.py: the mechanical checks of /audit, read-only.

    audit.py [--dimension NAME]... [--project DIR] [--config-dir DIR]
             [--code-home DIR] [--validate]

Prints ONE JSON object, schema audit/v1:

    {"schema": "audit/v1", "notes": [...],
     "roots": [{"path", "kind", "name", "agents", "skills", "hooks"}],
     "dimensions": [{"name", "status": "scored"|"skipped", "score", "checked",
                     "faults": [{"path", "line", "code", "message"}]}],
     "overall": <int or null>}

Exit 0 with no fault, 1 with faults, 2 on a usage or read error.

It holds only what no other tool checks: the roots that really run (enabled
plugins, ~/.claude, the project), module links, `plugin:skill` and agent names
that resolve, hook commands that resolve, agent keys the loader ignores,
remotes that embed a credential, the freshness of the knowledge base. A
dimension with nothing to look at is `skipped` and left out of the average.
`claude plugin validate` (with --validate) covers the manifest and unreadable
frontmatter; it does not report unknown agent keys. YAML is not parsed: only
the top-level keys and their scalars are read, and YAML validity is left to
`validate`. A remote's URL is never printed, nor a command's arguments.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import importlib.util

HERE = os.path.dirname(os.path.abspath(__file__))
DIMENSIONS = ["agents", "skills", "hooks", "mcp", "settings", "security", "knowledge"]

# Points taken off 100 per fault, by code. A code absent from the table costs 10.
PENALTY = {
    "agents": {"frontmatter": 10, "unknown-key": 10, "ignored-in-plugin": 10, "bad-model": 10,
               "dangling-agent": 15, "dangling-skill": 15},
    "skills": {"frontmatter": 10, "module-link": 20, "skill-long": 10, "skill-big": 10, "description-long": 10,
               "dangling-skill": 15, "dangling-agent": 15, "plugin-validate": 10},
    "hooks": {"hook-missing": 25, "hook-not-executable": 25, "unreadable": 10},
    "mcp": {"mcp-command-missing": 20, "unreadable": 10},
    "settings": {"settings-parse": 30, "env-not-string": 5},
    "security": {"token-in-remote": 40},
    "knowledge": {},
}
MODELS = {"sonnet", "opus", "haiku", "fable", "inherit"}
KNOWN_MD = {"CLAUDE.md", "README.md", "SKILL.md", "INDEX.md", "MEMORY.md", "AGENTS.md", "CHANGELOG.md", "LICENSE.md"}
SOURCE_KINDS = ("agent", "skill", "command")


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


def scalar(key):
    return key["raw"].strip().strip("'\"") if key else ""


# -- roots -------------------------------------------------------------------

def run(cmd, timeout=30):
    try:
        done = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return None
    return done


def plugin_entries(config_dir, notes):
    """(installPath, id) of every enabled plugin, an installPath once."""
    entries = []
    done = run(["claude", "plugin", "list", "--json"]) if shutil.which("claude") else None
    if done is not None and done.returncode == 0:
        try:
            listed = json.loads(done.stdout)
            entries = [(e.get("installPath"), e.get("id", "")) for e in listed if e.get("enabled", True)]
        except (ValueError, AttributeError):
            entries = []
    if not entries:
        path = os.path.join(config_dir, "plugins", "installed_plugins.json")
        if os.path.isfile(path):
            notes.append("claude plugin list unavailable: every plugin of installed_plugins.json is counted")
            try:
                for pid, installs in (read_json(path).get("plugins") or {}).items():
                    entries += [(i.get("installPath"), pid) for i in installs or []]
            except (OSError, ValueError, AttributeError):
                notes.append("installed_plugins.json is unreadable")
    seen, out = set(), []
    for path, pid in entries:
        real = os.path.realpath(path) if path else None
        if real and real not in seen and os.path.isdir(real):
            seen.add(real)
            out.append((real, pid))
    return out


def manifest_paths(manifest, key, default):
    """The files or folders a plugin manifest gives for `key`, else the default one."""
    value = manifest.get(key)
    if isinstance(value, str):
        value = [value]
    if isinstance(value, list):
        return [p for p in value if isinstance(p, str)]
    return [default]


def md_files(base, rels, pattern):
    found = []
    for rel in rels:
        path = os.path.normpath(os.path.join(base, rel))
        if os.path.isfile(path):
            found.append(path)
        elif os.path.isdir(path):
            for dirpath, _dirs, files in os.walk(path):
                found += [os.path.join(dirpath, f) for f in files if pattern(f)]
    return sorted(found)


def build_root(kind, base, name, manifest=None, settings=None):
    manifest = manifest or {}
    plugin = kind == "plugin"
    root = {"kind": kind, "path": base, "name": name, "settings": settings, "manifest": manifest}
    root["agent_files"] = md_files(base, manifest_paths(manifest, "agents", "agents") if plugin else ["agents"],
                                   lambda f: f.endswith(".md"))
    skill_files = []
    for rel in manifest_paths(manifest, "skills", "skills") if plugin else ["skills"]:
        folder = os.path.normpath(os.path.join(base, rel))
        if os.path.isdir(folder):
            skill_files += [os.path.join(folder, d, "SKILL.md") for d in sorted(os.listdir(folder))
                            if os.path.isfile(os.path.join(folder, d, "SKILL.md"))]
    root["skill_files"] = skill_files
    root["command_files"] = md_files(base, ["commands"], lambda f: f.endswith(".md")) if plugin else []
    hooks = []
    if plugin:
        value = manifest.get("hooks")
        if isinstance(value, dict):
            hooks.append(("inline", value))
        for rel in [value] if isinstance(value, str) else value if isinstance(value, list) else [None]:
            path = os.path.normpath(os.path.join(base, rel or "hooks/hooks.json"))
            if isinstance(rel, str) or value is None or isinstance(value, list):
                if os.path.isfile(path):
                    hooks.append((path, None))
    elif settings and os.path.isfile(settings):
        hooks.append((settings, None))
    root["hook_sources"] = hooks
    return root


def find_roots(config_dir, project, notes):
    roots = []
    for base, pid in plugin_entries(config_dir, notes):
        manifest = {}
        mpath = os.path.join(base, ".claude-plugin", "plugin.json")
        if not os.path.isfile(mpath):
            mpath = os.path.join(base, "plugin.json")
        try:
            manifest = read_json(mpath) if os.path.isfile(mpath) else {}
        except (OSError, ValueError):
            notes.append("unreadable manifest: " + mpath)
        name = manifest.get("name") if isinstance(manifest, dict) else None
        roots.append(build_root("plugin", base, name or pid.split("@")[0] or os.path.basename(base),
                                manifest if isinstance(manifest, dict) else {}))
    roots.append(build_root("user", config_dir, "user", settings=os.path.join(config_dir, "settings.json")))
    pdir = os.path.join(project, ".claude")
    if os.path.realpath(pdir) != os.path.realpath(config_dir):
        roots.append(build_root("project", pdir, "project", settings=os.path.join(pdir, "settings.json")))
    return roots


def namespace(roots):
    """The ids `plugin:name` that exist, by kind."""
    known = {k: set() for k in SOURCE_KINDS}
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
        for path in root["command_files"]:
            known["command"].add(root["name"] + ":" + os.path.basename(path)[:-3])
    return known


# -- references --------------------------------------------------------------

REF = re.compile(r"(?<![\w:.-])(kodflow-[a-z0-9-]+):([a-z0-9][a-z0-9-]*)")


def dangling_refs(text, line0, known):
    """(line, id, code) of every kodflow `plugin:name` that resolves to nothing."""
    out = []
    for n, line in enumerate(text.split("\n")):
        for m in REF.finditer(line):
            ident = m.group(1) + ":" + m.group(2)
            if any(ident in known[k] for k in SOURCE_KINDS):
                continue
            as_agent = "subagent_type" in line[:m.start()] or "agent" in line[max(0, m.start() - 12):m.start()].lower()
            out.append((line0 + n, ident, "dangling-agent" if as_agent else "dangling-skill"))
    return out


MD_REF = re.compile(r"`([A-Za-z0-9_./${}-]+\.md)`")
LOCAL_PREFIX = ("_shared/", "references/", "scripts/", "../", "./", "skills/", "${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-devops/0.0.0-r8d08bdf1d095/")


def module_links(path, text, root):
    """(line, ref) of every backticked *.md that points into the plugin and does not exist."""
    skill_dir = os.path.dirname(path)
    skills_dir = os.path.dirname(skill_dir)
    out = []
    for n, line in enumerate(text.split("\n")):
        for m in MD_REF.finditer(line):
            ref = m.group(1)
            if ref in KNOWN_MD or "*" in ref or "<" in ref or "$" in ref.replace("${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-devops/0.0.0-r8d08bdf1d095/", ""):
                continue
            if "/" in ref and not ref.startswith(LOCAL_PREFIX):
                continue
            rel = ref.replace("${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-devops/0.0.0-r8d08bdf1d095/", "")
            bases = [skill_dir, skills_dir, root["path"]]
            if not any(os.path.isfile(os.path.normpath(os.path.join(b, rel))) for b in bases):
                out.append((n + 1, ref))
    return out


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
            if not keys.get("description"):
                faults.append(fault(path, 1, "frontmatter", "`description` is missing"))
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
            for line, ident, code in dangling_refs(body, body_line, ctx["known"]):
                faults.append(fault(path, line, code, "`%s` resolves to nothing" % ident))
    return faults, checked


def check_skills(ctx):
    faults, checked = [], 0
    for root in ctx["roots"]:
        for path in root["skill_files"]:
            checked += 1
            try:
                keys, body, body_line, err = frontmatter(path)
            except (OSError, UnicodeDecodeError) as e:
                faults.append(fault(path, 0, "frontmatter", "unreadable: " + str(e)))
                continue
            if err:
                faults.append(fault(path, 1, "frontmatter", err))
                continue
            size = len(" ".join(scalar(keys.get("description")).split())) + \
                len(" ".join(scalar(keys.get("when_to_use")).split()))
            if size > 1536:
                faults.append(fault(path, 1, "description-long",
                                    "description and when_to_use hold %d characters, the limit is 1536" % size))
            if body.count("\n") > 500:
                faults.append(fault(path, 1, "skill-long", "%d lines, over the 500 of the guidance" % body.count("\n")))
            if len(body) > 20000:
                faults.append(fault(path, 1, "skill-big",
                                    "%d characters: what lies beyond 20000 is cut after a compaction" % len(body)))
            for line, ident, code in dangling_refs(body, body_line, ctx["known"]):
                faults.append(fault(path, line, code, "`%s` resolves to nothing" % ident))
            for md in [path] + [os.path.join(d, f) for d, _s, fs in os.walk(os.path.dirname(path))
                                for f in sorted(fs) if f.endswith(".md") and os.path.join(d, f) != path]:
                try:
                    text = body if md == path else read_text(md)
                except (OSError, UnicodeDecodeError):
                    continue
                first = body_line if md == path else 1
                for line, ref in module_links(md, text, root):
                    faults.append(fault(md, first + line - 1, "module-link", "`%s` does not exist" % ref))
        if ctx["validate"] and root["kind"] == "plugin":
            done = run(["claude", "plugin", "validate", "--json", root["path"]])
            if done is not None and done.stdout.strip():
                try:
                    report = json.loads(done.stdout)
                except ValueError:
                    report = None
                if isinstance(report, dict) and report.get("success") is False:
                    errors = (report.get("manifest") or {}).get("errors") or ["validation failed"]
                    for e in errors:
                        faults.append(fault(root["path"], 0, "plugin-validate",
                                            str(e.get("message", e) if isinstance(e, dict) else e)))
    return faults, checked


def hook_line(path, command):
    try:
        for n, line in enumerate(read_text(path).split("\n"), 1):
            if command in line or json.dumps(command)[1:-1] in line:
                return n
    except OSError:
        pass
    return 0


# The variable a plugin hook command reads; spelled in two pieces so that the
# script is not taken for a command that expects the plugin root substituted.
PLUGIN_ROOT_VAR = "CLAUDE_" + "PLUGIN_ROOT"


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
                    entries, malformed = hooks.entries_in(inline.get("hooks") or inline)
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
    return faults, checked


def check_mcp(ctx):
    faults, checked = [], 0
    files = [os.path.join(ctx["config_dir"], "mcp.json"), os.path.join(ctx["project"], ".mcp.json")]
    files += [os.path.join(r["path"], ".mcp.json") for r in ctx["roots"] if r["kind"] == "plugin"]
    for path in files:
        if not os.path.isfile(path):
            continue
        plugin = next((r["path"] for r in ctx["roots"] if r["kind"] == "plugin" and path.startswith(r["path"] + os.sep)), "")
        try:
            servers = read_json(path).get("mcpServers") or read_json(path).get("servers") or {}
        except (OSError, ValueError, AttributeError) as e:
            faults.append(fault(path, 0, "unreadable", "cannot be read: " + str(e)))
            continue
        for name, server in servers.items():
            command = server.get("command") if isinstance(server, dict) else None
            if not command:
                checked += 1 if isinstance(server, dict) and server.get("url") else 0
                continue
            checked += 1
            command = os.path.expanduser(command.replace("${CODEX_HOME:-$HOME/.codex}/plugins/cache/kodflow/kodflow-devops/0.0.0-r8d08bdf1d095", plugin))
            if "$" in command:
                continue
            found = os.path.isfile(command) and os.access(command, os.X_OK) if "/" in command else shutil.which(command)
            if not found:
                faults.append(fault(path, 0, "mcp-command-missing",
                                    "server `%s`: `%s` is not an executable on this machine" % (name, command)))
    return faults, checked


def check_settings(ctx):
    faults, checked = [], 0
    for path in (os.path.join(ctx["config_dir"], "settings.json"), os.path.join(ctx["project"], ".claude", "settings.json")):
        if not os.path.isfile(path):
            continue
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
        for second in sorted(os.listdir(p1)):
            p2 = os.path.join(p1, second)
            if os.path.isdir(p2) and os.path.exists(os.path.join(p2, ".git")):
                repos.append(p2)
    faults = []
    for repo in repos:
        done = run(["git", "-C", repo, "config", "--get-regexp", r"^remote\..*\.url$"], 10)
        if done is None or done.returncode != 0:
            continue
        if any(leaks(line.split(None, 1)[1]) for line in done.stdout.splitlines() if " " in line):
            faults.append(fault(repo, 0, "token-in-remote",
                                "a remote embeds a credential: rotate it, then use a credential helper"))
    ctx["notes"].append("security: scanned %s, %d repositories" % (home, len(repos)))
    return faults, len(repos)


def check_knowledge(ctx):
    index = os.path.join(ctx["config_dir"], "docs", "INDEX.json")
    if not os.path.isfile(index):
        return None
    try:
        data = read_json(index)
    except (OSError, ValueError) as e:
        return [fault(index, 0, "unreadable", "cannot be read: " + str(e))], 0
    docs = data.get("documents") or []
    faults = []
    for doc in docs:
        if doc.get("status") == "expired":
            faults.append(fault(os.path.join(ctx["config_dir"], "docs", doc.get("path", "")), 0, "expired",
                                "expired: refresh it with /search --refresh <topic>"))
    newest = 0
    docs_dir = os.path.join(ctx["config_dir"], "docs")
    for d, _s, files in os.walk(docs_dir):
        for f in files:
            if f.endswith(".md") and f not in ("INDEX.md", "README.md"):
                newest = max(newest, os.path.getmtime(os.path.join(d, f)))
    if newest > os.path.getmtime(index):
        faults.append(fault(index, 0, "index-stale", "older than its newest source document"))
    ctx["by_status"] = data.get("by_status") or {}
    return faults, len(docs)


CHECKS = {"agents": check_agents, "skills": check_skills, "hooks": check_hooks, "mcp": check_mcp,
          "settings": check_settings, "security": check_security, "knowledge": check_knowledge}


def score(name, faults, checked, ctx):
    if name == "knowledge":
        total = max(checked, 1)
        counts = ctx.get("by_status") or {}
        stale = counts.get("stale", 0) * 100.0 / total
        expired = counts.get("expired", 0) * 100.0 / total
        value = 100 - stale / 2 - expired - (10 if any(f["code"] == "index-stale" for f in faults) else 0)
        return max(0, int(round(value)))
    return max(0, 100 - sum(PENALTY[name].get(f["code"], 10) for f in faults))


def main(argv):
    parser = argparse.ArgumentParser(prog="audit.py", description=__doc__.split("\n")[1])
    parser.add_argument("--dimension", action="append", choices=DIMENSIONS, help="repeatable; default all")
    parser.add_argument("--project", default=os.getcwd())
    parser.add_argument("--config-dir", default=os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"))
    parser.add_argument("--code-home", default=None)
    parser.add_argument("--validate", action="store_true", help="also run `claude plugin validate` per plugin")
    args = parser.parse_args(argv)
    for flag in ("project",):
        if not os.path.isdir(getattr(args, flag)):
            print("audit.py: --%s %s is not a directory" % (flag, getattr(args, flag)), file=sys.stderr)
            return 2
    notes = []
    config_dir = os.path.abspath(args.config_dir)
    project = os.path.abspath(args.project)
    roots = find_roots(config_dir, project, notes)
    ctx = {"roots": roots, "known": namespace(roots), "config_dir": config_dir, "project": project,
           "validate": args.validate, "notes": notes, "code_home": code_home(args.code_home, project, notes)}
    wanted = args.dimension or DIMENSIONS
    dimensions = []
    for name in DIMENSIONS:
        if name not in wanted:
            continue
        result = CHECKS[name](ctx)
        if result is None or (result[1] == 0 and not result[0]):
            dimensions.append({"name": name, "status": "skipped", "score": None, "checked": 0, "faults": [],
                               "reason": "nothing found"})
            continue
        faults, checked = result
        dimensions.append({"name": name, "status": "scored", "score": score(name, faults, checked, ctx),
                           "checked": checked, "faults": faults})
    scored = [d["score"] for d in dimensions if d["status"] == "scored"]
    if ctx.get("hooks_not_checked"):
        notes.append("hooks: %d command(s) are not followed by this reader: read them by hand" % ctx["hooks_not_checked"])
    out = {
        "schema": "audit/v1",
        "notes": notes,
        "roots": [{"path": r["path"], "kind": r["kind"], "name": r["name"], "agents": len(r["agent_files"]),
                   "skills": len(r["skill_files"]), "hooks": len(r["hook_sources"])} for r in roots],
        "dimensions": dimensions,
        "overall": int(round(sum(scored) / len(scored))) if scored else None,
    }
    print(json.dumps(out, indent=2))
    return 1 if any(d["faults"] for d in dimensions) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
