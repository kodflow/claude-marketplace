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
            "cat | sort -u", "cat || true", "cat 2>/dev/null; exit 0", "sh -eu ~/.claude/hooks/ok.sh",
            'python3 "${CLAUDE_PROJECT_DIR}/x.py"', "python3 x.py", "if [ -f x ]; then cat x; fi", "cat >&2 <x",
            "exec ~/.claude/hooks/ok.sh", "env A=1 cat", "cat\n# a comment\ntrue", "cat &>/dev/null &",
            {"command": f"{h}/my hooks/ok.sh", "args": ["x"]}, {"type": "prompt", "prompt": "Think."},
            "command -v cat", "command -v no-such-program-here", "command cat", "exec 2>/dev/null; cat",
            "true # ; no-such-program-here", "cat # don't; $(x)", "cat a#b '#' \"# ; x\"", "cat \\\n  x",
            "cat 'a;b' \"c|d\" e\\;f", "ca\\\nt x", "\"ca\\\nt\" x",
            "cat x \\\n  # a comment", "readonly A=1; declare -x B=1; let x=1; getopts a b; mapfile -t c; cat",
            "/usr/bin/env A=1 cat", "echo '$(x)'", "sh", "python3 -", "cat | sh -s x", "sh --version",
            "sh -euo pipefail ~/.claude/hooks/ok.sh", "bash -o pipefail +x ~/.claude/hooks/ok.sh",
            f"cd /somewhere && {h}/hooks/ok.sh && cat && sh {h}/hooks/ok.sh",
            # Claude Code replaces its own placeholders, whatever quotes them
            "python3 '${CLAUDE_PROJECT_DIR}/x.py'", {"command": "python3", "args": ["${CLAUDE_PROJECT_DIR}/x.py"]},
            "A=1; sh \"$HOME/.claude/hooks/ok.sh\"", "HOME=/nowhere sh ~/.claude/hooks/ok.sh",
            "export HOME; sh \"$HOME/.claude/hooks/ok.sh\"", "cat \"\\$HOME\"", "~/'.claude/my hooks/ok.sh'",
        ]
        broken = {
            f"{h}/hooks/no.sh": f"MISSING {h}/hooks/no.sh",
            f"sh {h}/hooks/no.sh": f"MISSING {h}/hooks/no.sh",
            "cat | ~/.claude/hooks/no.sh": f"MISSING {h}/hooks/no.sh",
            "true && no-such-program-here -x": "MISSING no-such-program-here",
            f"A=1 {h}/hooks/plain.sh": f"NOT-EXECUTABLE {h}/hooks/plain.sh",
            "python3 -W ignore no.py": "MISSING no.py",
            "command no-such-program-here": "MISSING no-such-program-here",
            "cat a#b; no-such-program-here": "MISSING no-such-program-here",
            "# a comment\nno-such-program-here": "MISSING no-such-program-here",
            "cd /somewhere && no-such-program-here": "MISSING no-such-program-here",
            "cd /somewhere; /definitely-absent/x": "MISSING /definitely-absent/x",
            "sh -e /definitely-absent/hook.sh": "MISSING /definitely-absent/hook.sh",
            "sh -euo pipefail /definitely-absent/hook.sh": "MISSING /definitely-absent/hook.sh",
            "echo \\\\\nno-such-program-here": "MISSING no-such-program-here",
            "# note \\\nno-such-program-here": "MISSING no-such-program-here",
            "\\'a\\\nb\\'": "MISSING 'ab'",
            "/usr/bin/env python3 no.py": "MISSING no.py",
            "/definitely-absent/env cat": "MISSING /definitely-absent/env",
            "echo cd; ./nope": "MISSING ./nope",
            "grep cd /etc/passwd; sh nope.sh": "MISSING nope.sh",
            # Single quotes expand nothing, double quotes no `~`
            "sh '~/.claude/hooks/ok.sh'": "MISSING ~/.claude/hooks/ok.sh",
            'sh "~/.claude/hooks/ok.sh"': "MISSING ~/.claude/hooks/ok.sh",
            "sh '$HOME/.claude/hooks/ok.sh'": "MISSING $HOME/.claude/hooks/ok.sh",
            'sh "\\$HOME/.claude/hooks/ok.sh"': "MISSING $HOME/.claude/hooks/ok.sh",
            "sh \\~/.claude/hooks/ok.sh": "MISSING ~/.claude/hooks/ok.sh",
        }
        unread = [
            "cat 'open", "$UNSET_HERE/x.sh", "for f in a b; do cat $f; done", 'x="$(cat y)"; cat', "[[ -f x && -f y ]]",
            r"printf '%s\n' ';' no-such-program-here", "cat '>' x", "cat \";\" | cat",
            "sh -c 'nowhere | x'", "sh -ce 'echo ok'", "sh -ec 'echo ok'", "python3 -c 'x'", "python3 -Ic 'x'",
            "python3 -m x", "PATH=/definitely-absent cat", "PATH=/definitely-absent no-such-program-here",
            "export PATH=/definitely-absent; no-such-program-here", "env PATH=/definitely-absent cat",
            "env -i sh /definitely-absent/hook.sh", "exec -a x cat", "nohup -- cat", "command -p cat", "time -p cat",
            "cd /somewhere && ./ok.sh", "pushd /somewhere; sh ok.sh", "popd; hooks/ok.sh",
            "if cd /x; then . ./ok.sh; fi",
            "builtin cd /x; ./ok.sh", "command -p cd /x; ./ok.sh", "/usr/bin/env -i sh /definitely-absent/hook.sh",
            "/usr/bin/env PATH=/x cat", "/usr/bin/env python3 -c 'x'", "declare -x PATH=/x; no-such-program-here",
            "readonly PATH=/x; no-such-program-here", "find . -name x -exec cat {} \\;",
            "f() { cat; }; f", "case x in a) cat;; b) cat;; esac", "cat <<EOF\nno-such-program-here\nEOF",
        ]
        # A name that the line itself has changed
        unread += [f'{before}; sh {word}' for before in ("export HOME=/nowhere", "HOME=/nowhere", "unset HOME",
                   "declare -x HOME=/nowhere", "read -r HOME") for word in ('"$HOME/.claude/hooks/ok.sh"', "~/.claude/hooks/ok.sh")]
        unread += ["unset PATH; cat", "~'x'/ok.sh", "export HOME=/nowhere; sh ${HOME}/x"]
        # node may be absent where this runs: a stand-in, given by its path
        (h / "node").write_text("#!/bin/sh\n")
        (h / "node").chmod(0o755)
        unread += [f"{h}/node {option} 'x'" for option in ("-e", "--eval", "-p", "--print")]
        broken[f"{h}/node -r x /definitely-absent/hook.js"] = "MISSING /definitely-absent/hook.js"
        no = f"MISSING {h}/hooks/no.sh"
        both = ['sh ~/.claude/hooks/no.sh; "$UNSET_HERE/x"', '"$UNSET_HERE/x"; sh ~/.claude/hooks/no.sh',
                "sh ~/.claude/hooks/no.sh; cat $(x)", "sh ~/.claude/hooks/no.sh | sh -c 'x'",
                "find . -name x -exec rm {} \\; ; sh ~/.claude/hooks/no.sh", "~/.claude/hooks/no.sh ';'",
                "tr '|' ' ' <x; sh ~/.claude/hooks/no.sh"]
        faulty = [{"hooks": [{"command": f"sh {h}/hooks/no.sh"}]}]
        shapes = [{"hooks": []}, "x", 5, [5], ["x"], [None], [{"hooks": {}}], [{"hooks": ["x"]}], [{"hooks": [None]}],
                  [{"hooks": [{"command": 5}]}], [{"hooks": [{"type": "command"}]}],
                  [{"hooks": [{"command": "cat", "args": "x"}]}], [{"hooks": [{"command": "cat", "args": [5]}]}],
                  [{"type": "command", "command": "/absent"}], [{"hooks": [{}]}], [{"hooks": [{"cmd": "/absent"}]}],
                  [{"hooks": [{"type": "comand", "run": "/absent"}]}], [{"matcher": "Bash"}], [{"hooks": None}]]

        wrong = [(c, got) for c in sound if (got := run(c))]
        wrong += [(c, got) for c, want in broken.items() if (got := run(c)) != [want]]
        wrong += [(c, got) for c in unread if (got := run(c)) != f"NOT-CHECKED {c}".split("\n")]
        wrong += [(c, got) for c in both if (got := run(c)) != [no, f"NOT-CHECKED {c}"]]
        # A malformed event is named once, and its neighbours are read: in another event and in its own list
        for shape in shapes:
            inside = [*shape, *faulty] if isinstance(shape, list) else shape
            for hooks in ({"Stop": shape, "Setup": faulty}, {"Setup": faulty, "Stop": inside}):
                got = run(text=json.dumps({"hooks": hooks}))
                if len(got) != 3 or got[0] != no or not got[1].startswith("NOT-CHECKED Stop: ") \
                        or not got[2].endswith(" 1 fault(s), 1 not checked"):
                    wrong.append((hooks, got))
        got = run(text=json.dumps({"hooks": {"Stop": [5, *faulty]}}))
        wrong += [("beside a malformed matcher", got)] if got[0] != no else []
        got = run({"command": "sh", "args": ["-c", ";"]})
        wrong += [("the arguments are printed", got)] if got != ["NOT-CHECKED sh -c ';'"] else []
        for arg in ("~/.claude/hooks/ok.sh", "$HOME/.claude/hooks/ok.sh"):
            got = run({"command": "sh", "args": [arg]})
            wrong += [("args are not expanded", got)] if got != [f"MISSING {arg}"] else []
        got = run({"command": "sh", "args": ["${CLAUDE_PLUGIN_DATA}/x.sh"]})
        wrong += [("a placeholder without a value", got)] if got != ["NOT-CHECKED sh '${CLAUDE_PLUGIN_DATA}/x.sh'"] else []
        got = run('export HOME=/nowhere; sh "$HOME/x"; no-such-program-here')
        wrong += [("the other commands are still read", got)] if got[:1] != ["MISSING no-such-program-here"] or len(got) != 2 else []
        totals = run("cat", f"sh {h}/hooks/no.sh", "cat 'open")
        wrong += [("three at once", totals)] if len(totals) != 2 else []
        for text, want in (("{}", "0 hook command(s), 0 fault(s), 0 not checked"), ('{"hooks": null}', "0 hook"),
                           ("{", "NOT-CHECKED "), ("[]", "NOT-CHECKED "), ('{"hooks": []}', "NOT-CHECKED "),
                           ('{"hooks": "x"}', "NOT-CHECKED "), ('{"hooks": {"Stop": null}}', "0 hook")):
            if not (got := run(text=text)) or not got[-1].startswith(want):
                wrong.append((text, got))
    total = len(sound) + len(broken) + len(unread) + len(both) + 2 * len(shapes) + 14
    for command, got in wrong:
        print(f"  FAIL {command!r}: {got}")
    print(f"audit hooks: {total - len(wrong)}/{total} cases correct")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
