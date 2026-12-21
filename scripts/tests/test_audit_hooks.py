#!/usr/bin/env python3
"""The hook check of the audit skill: a working hook is never called missing.

Each command is written alone in a settings.json, in a throwaway home.
"""
import json, os, pathlib, subprocess, sys, tempfile

SCRIPT = pathlib.Path(__file__).resolve().parents[2] / "plugins/kodflow-devops/skills/audit/scripts/hook_commands.py"


def main():
    with tempfile.TemporaryDirectory() as tmp:
        home = pathlib.Path(tmp).resolve() / "home"
        for path, mode in ((".claude/hooks/ok.sh", 0o755), (".claude/my hooks/ok.sh", 0o755),
                           (".claude/hooks/plain.sh", 0o644), ("project/x.py", 0o644)):
            (home / path).parent.mkdir(parents=True, exist_ok=True)
            (home / path).write_text("#!/bin/sh\n")
            (home / path).chmod(mode)
        env = {"HOME": str(home), "PATH": os.environ["PATH"]}
        settings = home / ".claude/settings.json"

        def run(*entries, text=None):
            settings.write_text(text if text is not None else json.dumps(
                {"hooks": {"Stop": [{"hooks": [e if isinstance(e, dict) else {"command": e} for e in entries]}]}}))
            done = subprocess.run([sys.executable, "-I", str(SCRIPT)], capture_output=True, text=True, env=env,
                                  cwd=home / "project")
            assert done.returncode == 0, done.stderr
            return done.stdout.splitlines()[:-1] if text is None else done.stdout.splitlines()

        h = home / ".claude"
        sound = [
            f"{h}/hooks/ok.sh", f"sh {h}/hooks/plain.sh", "~/.claude/hooks/ok.sh", "$HOME/.claude/hooks/ok.sh",
            '"$HOME"/.claude/hooks/ok.sh --x', f"FOO=1 BAR='a b' {h}/hooks/ok.sh", f'"{h}/my hooks/ok.sh"',
            "cat | sort -u", "cat || true", "cat 2>/dev/null; exit 0", "sh -c 'nowhere | x'", "sh -eu ~/.claude/hooks/ok.sh",
            'python3 "${CLAUDE_PROJECT_DIR}/x.py"', "python3 x.py", "if [ -f x ]; then cat x; fi", "cat >&2 <x",
            "exec ~/.claude/hooks/ok.sh", "env A=1 cat", "cat\n# a comment\ntrue", "cat &>/dev/null &",
            {"command": f"{h}/my hooks/ok.sh", "args": ["x"]}, {"type": "prompt", "prompt": "Think."},
        ]
        broken = {
            f"{h}/hooks/no.sh": f"MISSING {h}/hooks/no.sh",
            f"sh {h}/hooks/no.sh": f"MISSING {h}/hooks/no.sh",
            "cat | ~/.claude/hooks/no.sh": f"MISSING {h}/hooks/no.sh",
            "true && no-such-program-here -x": "MISSING no-such-program-here",
            f"A=1 {h}/hooks/plain.sh": f"NOT-EXECUTABLE {h}/hooks/plain.sh",
            "python3 -W ignore no.py": "MISSING no.py",
        }
        unread = ["cat 'open", "$UNSET_HERE/x.sh", "for f in a b; do cat $f; done", 'x="$(cat y)"; cat', "[[ -f x && -f y ]]"]

        wrong = [(c, got) for c in sound if (got := run(c))]
        wrong += [(c, got) for c, want in broken.items() if (got := run(c)) != [want]]
        wrong += [(c, got) for c in unread if (got := run(c)) != [f"NOT-CHECKED {c}"]]
        totals = run("cat", f"sh {h}/hooks/no.sh", "cat 'open")
        wrong += [("three at once", totals)] if len(totals) != 2 else []
        for text, want in (("{}", "0 hook command(s), 0 fault(s), 0 not checked"), ('{"hooks": null}', "0 hook"),
                           ("{", "NOT-CHECKED ")):
            if not (got := run(text=text)) or not got[-1].startswith(want):
                wrong.append((text, got))
    total = len(sound) + len(broken) + len(unread) + 4
    for command, got in wrong:
        print(f"  FAIL {command!r}: {got}")
    print(f"audit hooks: {total - len(wrong)}/{total} cases correct")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
