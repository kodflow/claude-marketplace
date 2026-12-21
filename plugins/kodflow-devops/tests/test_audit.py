#!/usr/bin/env python3
"""skills/audit/scripts/audit.py on fixture trees, in a throwaway folder.

Nothing real is read: the config dir, the project and the code home are all
given on the command line, and a stub `claude` answers `plugin list`.
"""
import json, os, pathlib, subprocess, sys, tempfile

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
        write(self.bin / "claude", "#!/bin/sh\n[ \"$1 $2\" = \"plugin list\" ] && cat <<'EOF'\n%s\nEOF\n" % json.dumps(listed), 0o755)

    def run(self, *args, claude=True):
        if claude:
            self.stub_claude()
        env = {"PATH": str(self.bin) + ":/usr/bin:/bin", "HOME": str(self.tmp / "home")}
        done = subprocess.run([sys.executable, "-I", str(SCRIPT), "--project", str(self.proj),
                               "--config-dir", str(self.conf), "--code-home", str(self.code), *args],
                              capture_output=True, text=True, env=env)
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
        box.run(claude=False)
        check("installed_plugins.json gives the root", [r["name"] for r in box.data["roots"] if r["kind"] == "plugin"] == ["kodflow-demo"], box.out)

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
        write(base / "skills/s/SKILL.md", "---\nname: s\ndescription: d\n---\nRead `present.md` and `missing.md`.\n")
        write(base / "skills/s/present.md", "x\n")
        box.run()
        faults = box.dim("skills")["faults"]
        check("a broken module link is found, a present one is not",
              [f["code"] for f in faults] == ["module-link"] and "missing.md" in faults[0]["message"], box.out)
        check("the fault carries the line", faults[0]["line"] == 5, faults)
        check("a fault gives exit 1", box.rc == 1)
        check("the score drops", box.dim("skills")["score"] == 80)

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
                          ("ssh", "ssh://git@example.com/team/ssh.git")):
            repo = box.code / name
            repo.mkdir()
            subprocess.run(["git", "init", "-q", str(repo)], check=True)
            subprocess.run(["git", "-C", str(repo), "remote", "add", "origin", url], check=True)
        box.run()
        check("two remotes with a credential are found, the others not",
              [os.path.basename(f["path"]) for f in box.dim("security")["faults"]] == ["leaky", "tokenish"], box.out)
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

        # -- settings
        box = Box(tmp + "/settings")
        write(box.conf / "settings.json", "{not json")
        box.run()
        check("a settings.json that does not parse is a fault", box.codes("settings") == ["settings-parse"], box.out)
        write(box.conf / "settings.json", json.dumps({"env": {"A": "1", "B": 2}}))
        box.run()
        check("a non-string env value is a fault", box.codes("settings") == ["env-not-string"], box.out)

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
