#!/usr/bin/env python3
"""skills/audit/scripts/audit.py on fixture trees, in a throwaway folder.

Nothing real is read: the config dir, the project and the code home are all
given on the command line, and a stub `claude` answers `plugin list`.
"""
import datetime, json, os, pathlib, shutil, subprocess, sys, tempfile

SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "skills/audit/scripts/audit.py"
PASS = FAIL = 0


def check(name, ok, detail=""):
    global PASS, FAIL
    print(("  ok    " if ok else "  FAIL  ") + name + ("" if ok else "\n        " + str(detail)))
    PASS, FAIL = PASS + ok, FAIL + (not ok)


def write(path, text, mode=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    if mode:
        path.chmod(mode)


class Box:
    def __init__(self, tmp):
        self.tmp = pathlib.Path(tmp).resolve()
        self.conf = self.tmp / "conf"
        self.proj = self.tmp / "proj"
        self.code = self.tmp / "code"
        self.bin = self.tmp / "bin"
        for d in (self.conf, self.proj, self.code, self.bin):
            d.mkdir(parents=True)
        self.plugins = []
        self.cwd = None

    def plugin(self, name, enabled=True, twice=False):
        base = self.tmp / "cache" / name
        write(base / ".claude-plugin/plugin.json", json.dumps({"name": name, "version": "1"}))
        self.plugins.append((name, base, enabled, twice))
        return base

    def stub_claude(self):
        listed = []
        for name, base, enabled, twice in self.plugins:
            entry = {"id": name + "@m", "enabled": enabled, "installPath": str(base)}
            listed += [entry, entry] if twice else [entry]
        write(self.bin / "claude", "#!/bin/sh\n[ \"$1 $2\" = \"plugin list\" ] && cat <<'EOF'\n%s\nEOF\n"
              "[ \"$1 $2\" = \"plugin validate\" ] && cat \"%s/validate.json\"\nexit 0\n" % (json.dumps(listed), self.tmp), 0o755)

    def run(self, *args, claude=True, script=SCRIPT, env=None):
        if claude:
            self.stub_claude()
        env = {"PATH": str(self.bin) + ":/usr/bin:/bin", "HOME": str(self.tmp / "home"), **(env or {})}
        done = subprocess.run([sys.executable, "-I", str(script), *(["--project", str(self.proj)] if not self.cwd else []),
                               "--config-dir", str(self.conf), "--code-home", str(self.code), *args],
                              capture_output=True, text=True, env=env, cwd=self.cwd)
        self.out, self.rc, self.err = done.stdout, done.returncode, done.stderr
        try:
            self.data = json.loads(done.stdout)
        except ValueError:
            self.data = None
        return self.data

    def dim(self, name):
        return next(d for d in self.data["dimensions"] if d["name"] == name)

    def codes(self, name):
        return sorted(f["code"] for f in self.dim(name)["faults"])


def main():
    with tempfile.TemporaryDirectory() as tmp:
        # -- an empty installation: nothing is a hundred
        box = Box(tmp + "/empty")
        box.run()
        check("an empty root exits 0", box.rc == 0, box.err)
        check("every dimension is skipped, none scored 100",
              all(d["status"] == "skipped" and d["score"] is None for d in box.data["dimensions"]), box.out)
        check("no overall score", box.data["overall"] is None)
        check("the schema is audit/v1", box.data["schema"] == "audit/v1")

        # -- the roots: enabled plugins only, an installPath once
        box = Box(tmp + "/roots")
        on = box.plugin("kodflow-demo", twice=True)
        box.plugin("kodflow-off", enabled=False)
        write(on / "agents/a.md", "---\nname: a\ndescription: d\n---\nBody\n")
        write(on / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\nBody\n")
        box.run()
        plugin_roots = [r for r in box.data["roots"] if r["kind"] == "plugin"]
        check("a disabled plugin is not a root", [r["name"] for r in plugin_roots] == ["kodflow-demo"], box.out)
        check("an installPath listed twice counts once", len(plugin_roots) == 1)
        check("the root counts its agents and skills", plugin_roots[0]["agents"] == 1 and plugin_roots[0]["skills"] == 1)
        check("a clean tree scores 100 and exits 0", box.dim("agents")["score"] == 100 and box.rc == 0, box.out)
        write(box.conf / "plugins/installed_plugins.json",
              json.dumps({"plugins": {"kodflow-demo@m": [{"installPath": str(on)}]}}))
        (box.bin / "claude").unlink()
        box.run(claude=False)
        check("installed_plugins.json gives the root", [r["name"] for r in box.data["roots"] if r["kind"] == "plugin"] == ["kodflow-demo"], box.out)

        settings = lambda path, state: write(path, json.dumps({"enabledPlugins": {"kodflow-demo@m": state}}))
        plugins = lambda: [r["name"] for r in box.data["roots"] if r["kind"] == "plugin"]
        check("no setting says that it is enabled: said", any("kodflow-demo@m: no setting" in n for n in box.data["notes"]), box.out)
        settings(box.conf / "settings.json", False)
        box.run(claude=False)
        check("without the claude command, a plugin that the settings disable is no root", plugins() == [], box.out)
        settings(box.proj / ".claude/settings.json", True)
        box.run(claude=False)
        check("the settings of the project win", plugins() == ["kodflow-demo"]
              and not any("no setting" in n for n in box.data["notes"]), box.out)

        # -- an agent that the manifest names twice, by its folder and by its path
        box = Box(tmp + "/twice")
        base = box.plugin("kodflow-demo")
        write(base / ".claude-plugin/plugin.json", json.dumps({"name": "kodflow-demo", "agents": ["./agents", "./agents/a.md"]}))
        write(base / "agents/a.md", "no frontmatter\n")
        box.run()
        check("an agent named twice counts once", (box.dim("agents")["checked"], box.dim("agents")["score"]) == (1, 0), box.out)

        # -- a dispatch names an agent, a skill of that name does not do
        box = Box(tmp + "/kind")
        base = box.plugin("kodflow-demo")
        write(base / "agents/a.md", "---\nname: a\ndescription: d\n---\nBody\n")
        write(base / "skills/run/SKILL.md", "---\nname: run\ndescription: d\n---\n`subagent_type: kodflow-demo:run`\n"
              "`subagent_type: \"kodflow-demo:a\"`, then the skill `kodflow-demo:run`\nThe agent opens `kodflow-demo:run`\n")
        box.run()
        check("a skill does not resolve an agent",
              [(f["line"], f["code"]) for f in box.dim("skills")["faults"]] == [(5, "dangling-agent")], box.out)

        # -- an empty list is no map of servers, an empty map is one
        box = Box(tmp + "/servers")
        write(box.proj / ".mcp.json", '{"mcpServers": []}')
        box.run()
        check("an empty list of servers is a fault", box.codes("mcp") == ["unreadable"], box.out)
        write(box.proj / ".mcp.json", '{"mcpServers": {}}')
        box.run()
        check("an empty map is none", box.dim("mcp")["status"] == "skipped", box.out)

        box = Box(tmp + "/alloff")
        off = box.plugin("kodflow-off", enabled=False)
        write(box.conf / "plugins/installed_plugins.json",
              json.dumps({"plugins": {"kodflow-off@m": [{"installPath": str(off)}]}}))
        box.run()
        check("every plugin disabled: none is a root", not [r for r in box.data["roots"] if r["kind"] == "plugin"], box.out)

        # -- two versions of one plugin in the cache: only the installed one is read
        box = Box(tmp + "/versions")
        now = box.plugin("kodflow-demo")
        write(now / "agents/a.md", "---\nname: a\ndescription: d\n---\nBody\n")
        old = box.tmp / "cache" / "kodflow-demo-old"
        write(old / "agents/stale.md", "no frontmatter\n")
        box.run()
        plugin_roots = [r for r in box.data["roots"] if r["kind"] == "plugin"]
        check("an older cached version is not read", len(plugin_roots) == 1 and box.dim("agents")["faults"] == [], box.out)

        # -- module links
        box = Box(tmp + "/links")
        base = box.plugin("kodflow-demo")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\nRead `./present.md` and `./missing.md`.\n")
        write(base / "skills/s/present.md", "x\n")
        box.run()
        faults = box.dim("skills")["faults"]
        check("a broken module link is found, a present one is not",
              [f["code"] for f in faults] == ["module-link"] and "missing.md" in faults[0]["message"], box.out)
        check("the fault carries the line", faults[0]["line"] == 5, faults)
        check("a fault gives exit 1", box.rc == 1)
        check("the only skill is at fault: 0", box.dim("skills")["score"] == 0)
        write(base / "skills/t/SKILL.md", "---\nname: t\ndescription: d\n---\nBody\n")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\n`./missing.md` `references/gone.md` `${CLAUDE_PLUGIN_ROOT}/lost.md`\n")
        box.run()
        check("one skill of two at fault, whatever its number of faults: 50", box.dim("skills")["score"] == 50, box.out)

        # -- a bare name is a note; a link, a path with a folder and a variable path are faults
        box = Box(tmp + "/bare")
        base = box.plugin("kodflow-demo")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\nWrite `plan.md` and `sources.md`.\n")
        box.run()
        notes = [n for n in box.data["notes"] if "bare file names" in n]
        check("a bare name that resolves to nothing is a note, listed apart, and takes no point",
              box.rc == 0 and box.dim("skills")["score"] == 100 and box.dim("skills")["faults"] == []
              and len(notes) == 1 and "SKILL.md:5 `plan.md`" in notes[0] and "`sources.md`" in notes[0], box.out)
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\n[plan](plan.md)\n`references/plan.md`\n"
              "`${CLAUDE_SKILL_DIR}/plan.md`\n")
        box.run()
        check("a Markdown link, a path with a folder and a ${CLAUDE_...} path are faults",
              sorted(f["line"] for f in box.dim("skills")["faults"]) == [5, 6, 7]
              and not any("bare file names" in n for n in box.data["notes"]), box.out)

        # -- a path that names its root is looked for there, nowhere else
        box = Box(tmp + "/rooted")
        base = box.plugin("kodflow-demo")
        write(base / "skills/s/references/guide.md", "`${CLAUDE_SKILL_DIR}/references/guide.md` `${CLAUDE_SKILL_DIR}/guide.md`\n")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\n`${CLAUDE_PLUGIN_ROOT}/references/guide.md`\n"
              "[g](${CLAUDE_PLUGIN_ROOT}/references/guide.md)\n`references/guide.md` [g](references/guide.md)\n"
              "`${CLAUDE_PLUGIN_ROOT}/skills/s/references/guide.md` `${CODEX_HOME:-$HOME/.codex}/skills/none.md`\n")
        box.run()
        check("the plugin root and the folder of the skill are not searched for each other's files",
              sorted((os.path.basename(f["path"]), f["line"]) for f in box.dim("skills")["faults"]) ==
              [("SKILL.md", 5), ("SKILL.md", 6), ("guide.md", 1)], box.out)

        # -- a workflow of a plugin has a name too, and some names are files of the user's project
        box = Box(tmp + "/workflow")
        base = box.plugin("kodflow-demo")
        write(base / "workflows/fan.js", "export const meta = { name: 'fan' }\n")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\n"
              "The workflow `kodflow-demo:fan`, the workflow `kodflow-demo:none`, `REVIEW.md`, `CONTRIBUTING.md`\n")
        box.run()
        check("a workflow resolves, an unknown one does not, a project's own document is no dead name",
              [f["message"] for f in box.dim("skills")["faults"]] == ["`kodflow-demo:none` resolves to nothing"], box.out)

        # -- Markdown links, and the supporting files
        box = Box(tmp + "/mdlinks")
        base = box.plugin("kodflow-demo")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\n"
              "[good](sub.md) [anchor](sub.md#part) [web](https://x.example/a.md) [mail](mailto:a@b.c) [here](#top)\n"
              "`[code](nowhere.md)`\n```\n[fenced](nowhere.md)\n```\n[the rest](missing.md \"title\") and [other](gone/x.txt#y)\n")
        write(base / "skills/s/sub.md", "x\n\ndispatch `kodflow-demo:gone` agent\n")
        box.run()
        got = sorted((os.path.basename(f["path"]), f["line"], f["code"], f["message"].split("`")[1]) for f in box.dim("skills")["faults"])
        check("dead Markdown links are found, the others are not; a dead name in a supporting file is found",
              got == [("SKILL.md", 10, "module-link", "gone/x.txt"), ("SKILL.md", 10, "module-link", "missing.md"),
                      ("sub.md", 3, "dangling-skill", "kodflow-demo:gone")], got)
        check("a fault says whose plugin it is", box.dim("skills")["faults"][0]["plugin"] == "kodflow-demo@m", box.out)

        # -- a plugin that is not enabled here
        box = Box(tmp + "/partial")
        base = box.plugin("kodflow-demo")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\n/kodflow-other:x, then `kodflow-other:y`\n")
        box.run()
        check("a name of a plugin that is not enabled is a note, not a fault", box.rc == 0 and
              "kodflow-other is not enabled here: 2 reference(s) to it are not checked" in box.data["notes"], box.out)

        # -- claude plugin validate
        box = Box(tmp + "/validate")
        base = box.plugin("kodflow-demo")
        bare = box.plugin("kodflow-bare")
        (bare / ".claude-plugin/plugin.json").unlink()
        write(base / "agents/a.md", "---\nname: a\ndescription: \"open\n---\nBody\n")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\nBody\n")
        write(box.tmp / "validate.json", json.dumps({"success": False, "manifest": {"file": "x", "errors": []}, "contents": [
            {"file": str(base / "agents/a.md"), "type": "agent", "errors": [{"path": "frontmatter", "message": "does not parse"}]}]}))
        box.run("--validate")
        check("an agent whose YAML does not parse is a fault of `agents`, with its file",
              [(f["path"], f["code"]) for f in box.dim("agents")["faults"]] == [(str(base / "agents/a.md"), "plugin-validate")]
              and box.dim("agents")["score"] == 0 and box.dim("skills")["score"] == 100, box.out)
        check("a plugin without a manifest is not validated", str(bare) not in box.out.split('"dimensions"')[1], box.out)
        write(box.tmp / "validate.json", json.dumps({"success": False, "manifest": {}, "contents": [
            {"file": str(base / "skills/s/SKILL.md"), "type": "skill", "errors": [{"message": "x"}]}]}))
        box.run("--validate")
        check("a skill that the scan counted is not counted again", (box.dim("skills")["checked"], box.dim("skills")["score"]) == (1, 0), box.out)
        write(box.tmp / "validate.json", "oops")
        box.run("--validate")
        check("an answer that is no JSON is a note", any("validate gave no result" in n for n in box.data["notes"]), box.out)

        # -- a manifest adds to the default folders
        box = Box(tmp + "/manifest")
        base = box.plugin("kodflow-demo")
        write(base / ".claude-plugin/plugin.json", json.dumps({"name": "kodflow-demo", "skills": ["./extra", "./one"],
              "hooks": ["./other.json", {"Stop": [{"hooks": [{"type": "command", "command": "/gone/b"}]}]}],
              "mcpServers": {"in": {"command": "/gone/c"}}}))
        for where in ("skills/s", "extra/e", "one"):
            write(base / where / "SKILL.md", "no frontmatter\n")
        for name, target in (("hooks/hooks.json", "/gone/a"), ("other.json", "/gone/d")):
            write(base / name, json.dumps({"hooks": {"Stop": [{"hooks": [{"type": "command", "command": target}]}]}}))
        box.run()
        check("the default skills and the listed ones are read", box.dim("skills")["checked"] == 3, box.out)
        check("so are the default hooks, the listed file and the inline ones",
              sorted(f["message"] for f in box.dim("hooks")["faults"]) == ["missing: /gone/a", "missing: /gone/b", "missing: /gone/d"], box.out)
        check("so are the MCP servers of the manifest", box.codes("mcp") == ["mcp-command-missing"], box.out)

        # -- MCP commands with a variable
        box = Box(tmp + "/mcp")
        write(box.proj / ".mcp.json", json.dumps({"mcpServers": {
            "a": {"command": "${HOME}/gone"}, "b": {"command": "${UNSET_HERE:-/gone/too}"}, "c": {"command": "${UNSET_HERE}/x"}}}))
        box.run()
        check("a variable is replaced, its default too", box.codes("mcp") == ["mcp-command-missing"] * 2 and box.dim("mcp")["checked"] == 2, box.out)
        check("one without a value is a note", any("server c " in n and "not followed" in n for n in box.data["notes"]), box.out)

        write(box.proj / "bin/server", "#!/bin/sh\n", 0o755)
        write(box.proj / ".mcp.json", json.dumps({"mcpServers": {"p": {"command": "${CLAUDE_PROJECT_DIR}/bin/server"}}}))
        box.run("--dimension", "mcp")
        check("the project folder is known without the hooks check", box.dim("mcp")["checked"] == 1 and box.rc == 0, box.out)

        # -- shapes that are not the expected ones
        box = Box(tmp + "/shapes")
        write(box.proj / ".mcp.json", '{"mcpServers": ["x"]}')
        write(box.conf / "mcp.json", '{"mcpServers": {"l": {"command": ["x"]}}}')
        write(box.conf / "docs/INDEX.json", '{"documents": ["x"]}')
        (box.code / "closed").mkdir()
        (box.code / "closed").chmod(0)
        box.run()
        (box.code / "closed").chmod(0o755)
        check("malformed MCP files are faults, not a traceback", box.data is not None and box.codes("mcp") == ["unreadable"] * 2, box.err)
        check("a malformed index is a fault", box.data is not None and box.codes("knowledge") == ["unreadable"], box.err)
        if os.getuid():
            check("a folder that cannot be listed is a note", any("cannot be listed" in n for n in box.data["notes"]), box.out)
        write(box.conf / "docs/INDEX.json", "[]")
        box.run()
        check("an index that is a list too", box.data is not None and box.codes("knowledge") == ["unreadable"], box.err)

        # -- plugin:skill and agent names
        box = Box(tmp + "/names")
        base = box.plugin("kodflow-demo")
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\nSee `kodflow-demo:s`, /kodflow-demo:gone and kodflow-demo:s again.\n")
        write(base / "agents/a.md", "---\nname: a\ndescription: d\n---\nsubagent_type: kodflow-demo:a then subagent_type: kodflow-demo:nope\n")
        box.run()
        check("a skill name that resolves is quiet, one that does not is a fault",
              box.codes("skills") == ["dangling-skill"], box.out)
        check("an agent name that does not resolve is a fault", box.codes("agents") == ["dangling-agent"], box.out)

        # -- agent keys
        box = Box(tmp + "/keys")
        base = box.plugin("kodflow-demo")
        write(base / "agents/ok.md", "---\nname: ok\ndescription: d\ntools:\n  - Read\n  - Grep\nomitClaudeMd: true\nautoCompactWindow: 100000\n---\nB\n")
        write(base / "agents/bad.md", "---\nname: bad\ndescription: d\nteamRole: x\nhooks: {}\npermissionMode: plan\n---\nB\n")
        box.run()
        by_path = {}
        for f in box.dim("agents")["faults"]:
            by_path.setdefault(os.path.basename(f["path"]), []).append(f["code"])
        check("a YAML list for tools, omitClaudeMd and autoCompactWindow are valid", "ok.md" not in by_path, by_path)
        check("an unknown key and two ignored ones are named", sorted(by_path["bad.md"]) ==
              ["ignored-in-plugin", "ignored-in-plugin", "unknown-key"], by_path)
        write(box.conf / "agents/user.md", "---\nname: user\ndescription: d\npermissionMode: plan\n---\nB\n")
        box.run()
        check("permissionMode is fine on a user agent", not any("user.md" in f["path"] for f in box.dim("agents")["faults"]))

        write(base / "agents/bad.md", "---\nname: bad # the name\ndescription: \"\"\nmodel: sonnet # pinned\n---\nB\n")
        write(base / "agents/ok.md", "---\nname: ok\ndescription: |\n  text # kept\nmodel: 'opus' # pinned\n---\nB\n")
        (box.conf / "agents/user.md").unlink()
        box.run()
        check("a comment after a value is no part of it; an empty description is a fault",
              [f["message"] for f in box.dim("agents")["faults"]] == ["`description` is missing or empty"], box.out)

        # -- hooks: a quoted path, a missing one, a hook that is not executable
        box = Box(tmp + "/hooks")
        base = box.plugin("kodflow-demo")
        write(base / "hooks/ok.sh", "#!/bin/sh\n", 0o755)
        write(base / "hooks/plain.sh", "#!/bin/sh\n", 0o644)
        hooks = {"hooks": {"Stop": [{"hooks": [
            {"type": "command", "command": '"${CLAUDE_PLUGIN_ROOT}/hooks/ok.sh" --x'},
            {"type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/hooks/gone.sh"},
            {"type": "command", "command": "${CLAUDE_PLUGIN_ROOT}/hooks/plain.sh"}]}]}}
        write(base / "hooks/hooks.json", json.dumps(hooks, indent=2))
        box.run()
        check("a quoted hook path resolves; the missing and non-executable ones are found",
              box.codes("hooks") == ["hook-missing", "hook-not-executable"], box.out)
        check("the hooks count is in the root", [r for r in box.data["roots"] if r["kind"] == "plugin"][0]["hooks"] == 1)

        # -- a remote that embeds a credential: the value must not be printed
        box = Box(tmp + "/remote")
        for name, url in (("leaky", "https:" + "//alice:s3cretpass@example.com/team/leaky.git"),
                          ("tokenish", "https:" + "//ghp" + "_AbCdEf0123456789@example.com/x.git"),
                          ("clean", "https://example.com/team/clean.git"),
                          ("push", "https://example.com/team/push.git"),
                          ("ssh", "ssh://git@example.com/team/ssh.git")):
            repo = box.code / name
            repo.mkdir()
            subprocess.run(["git", "init", "-q", str(repo)], check=True)
            subprocess.run(["git", "-C", str(repo), "remote", "add", "origin", url], check=True)
        subprocess.run(["git", "-C", str(box.code / "push"), "remote", "set-url", "--push", "origin",
                        "https:" + "//alice:s3cretpass@example.com/team/push.git"], check=True)
        box.run()
        check("the remotes with a credential are found, a push address included, the others not",
              [os.path.basename(f["path"]) for f in box.dim("security")["faults"]] == ["leaky", "push", "tokenish"], box.out)
        check("the fault names the remote and which address",
              [f["message"].split(":")[0] for f in box.dim("security")["faults"]] ==
              ["a credential is embedded in the %s address of origin" % k for k in ("fetch", "push", "fetch")], box.out)
        (box.code / "clean/.git/config").write_text("[broken\n")
        checked = box.dim("security")["checked"]
        box.run()
        check("a repository whose remotes cannot be read is said, not counted", box.dim("security")["checked"] == checked - 1
              and any("clean cannot be read" in n for n in box.data["notes"]), box.out)
        check("no part of a credential or of a URL is printed",
              not any(s in box.out for s in ("s3cretpass", "alice", "ghp_", "example.com")), box.out)
        check("the directory scanned is printed", str(box.code) in box.out)
        box.run("--code-home", str(box.tmp / "nowhere"))
        check("no code home: the dimension is skipped", box.dim("security")["status"] == "skipped")

        # -- knowledge
        box = Box(tmp + "/know")
        write(box.conf / "docs/a.md", "x\n")
        write(box.conf / "docs/INDEX.json", json.dumps({"by_status": {"fresh": 1, "stale": 1, "expired": 1},
              "documents": [{"path": "a.md", "status": "expired"}, {"path": "b.md", "status": "stale"},
                            {"path": "c.md", "status": "fresh"}]}))
        os.utime(box.conf / "docs/INDEX.json", (9999999999, 9999999999))
        box.run()
        check("an expired document is named", box.codes("knowledge") == ["expired"], box.out)
        check("stale and expired lower the score", box.dim("knowledge")["score"] == 100 - 17 - 33, box.dim("knowledge"))
        today = datetime.date.today()
        ago = lambda days: (today - datetime.timedelta(days=days)).isoformat()
        write(box.conf / "docs/INDEX.json", json.dumps({"by_status": {"fresh": 3}, "documents": [
            {"path": n + ".md", "status": "fresh", "verified": ago(d), "ttl_days": 90} for n, d in (("a", 400), ("b", 100), ("c", 90))]}))
        os.utime(box.conf / "docs/INDEX.json", (9999999999, 9999999999))
        box.run()
        check("the freshness is the one of today, not of the index", box.dim("knowledge").get("counts") ==
              {"fresh": 1, "stale": 1, "expired": 1} and box.codes("knowledge") == ["expired"], box.dim("knowledge"))

        # -- settings
        box = Box(tmp + "/settings")
        write(box.conf / "settings.json", "{not json")
        box.run()
        check("a settings.json that does not parse is a fault", box.codes("settings") == ["settings-parse"], box.out)
        write(box.conf / "settings.json", json.dumps({"env": {"A": "1", "B": 2}}))
        box.run()
        check("a non-string env value is a fault", box.codes("settings") == ["env-not-string"], box.out)

        # -- settings.local.json, and a run from a subfolder of the project
        box = Box(tmp + "/local")
        write(box.proj / ".claude/settings.local.json", json.dumps({"env": {"B": 2}, "hooks": {"Stop": [{"hooks": [
            {"type": "command", "command": "/gone/x.sh"}]}]}}))
        subprocess.run(["git", "init", "-q", str(box.proj)], check=True)
        (box.proj / "sub").mkdir()
        box.cwd = box.proj / "sub"
        box.run()
        check("settings.local.json is read, from a subfolder too",
              box.codes("settings") == ["env-not-string"] and box.codes("hooks") == ["hook-missing"], box.out)

        # -- the copy that Codex runs reads the folder of Codex, the other one does not
        box = Box(tmp + "/codex")
        home = box.tmp / "home/.codex"
        write(home / "agents/mine.md", "no frontmatter\n")
        box.run()
        check("the folder of Codex is not a root for Claude Code",
              "codex" not in [r["kind"] for r in box.data["roots"]] and box.dim("agents")["status"] == "skipped", box.out)
        shutil.copytree(SCRIPT.parents[1], home / "skills/audit")
        box.run(script=home / "skills/audit/scripts/audit.py")
        check("the copy of Codex names a bad agent of ~/.codex/agents",
              [f["path"] for f in box.dim("agents")["faults"]] == [str(home / "agents/mine.md")], box.out)
        write(home / "skills/mine/SKILL.md", "---\nname: mine\ndescription: d\n---\n"
              "`${CODEX_HOME:-$HOME/.codex}/skills/mine/SKILL.md`\n`${CODEX_HOME:-$HOME/.codex}/skills/mine/gone.md`\n")
        for copy in (home / "skills/audit", *(p for p in (SCRIPT.parents[5] / "codex/skills/audit",) if p.is_dir())):
            if copy != home / "skills/audit":
                shutil.rmtree(home / "skills/audit")
                shutil.copytree(copy, home / "skills/audit")
            box.run(script=home / "skills/audit/scripts/audit.py")
            check("a path under the folder of Codex is followed",
                  [f["line"] for f in box.dim("skills")["faults"] if "skills/mine" in f["path"]] == [6], box.out)
        shutil.copytree(home, box.tmp / "other")
        box.run(script=box.tmp / "other/skills/audit/scripts/audit.py", env={"CODEX_HOME": str(box.tmp / "other")})
        check("CODEX_HOME moves that folder",
              [f["path"] for f in box.dim("agents")["faults"]] == [str(box.tmp / "other/agents/mine.md")], box.out)

        # -- --dimension and usage
        box.run("--dimension", "settings")
        check("--dimension limits the run", [d["name"] for d in box.data["dimensions"]] == ["settings"])
        box.run("--dimension", "nonsense")
        check("an unknown dimension is exit 2", box.rc == 2)
        done = subprocess.run([sys.executable, "-I", str(SCRIPT), "--project", str(box.tmp / "none")],
                              capture_output=True, text=True)
        check("a project that is not a folder is exit 2", done.returncode == 2)

    print("\n%d passed, %d failed" % (PASS, FAIL))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
