#!/usr/bin/env python3
"""validate-latest.py <gap file> [root] — `claude plugin validate --strict` on every plugin.

For the advisory plugins-latest lane: a newer engine's types and rules report
the plugins differently, long before a user's session breaks on it. Prints the
findings in what the plugins ship first, one line each, then only counts those
in their tests (node types the engine does not carry, mostly). Appends the
first ones, and never the tests', to the gap file: that is what the rolling
issue shows, and its signature, so a line holds nothing that changes between
two runs on the same tree.

A plugin the validator refuses without a finding, or answers without a report,
is a finding of its own. Exits 0 whatever it finds: the verdict is the
issue's. CLAUDE_BIN names the engine (default: claude on PATH).
"""
import json, os, pathlib, re, subprocess, sys

ISSUE_LINES = 50
LINE = 300


def report(claude, plugin):
    """The validator's JSON, or None when it printed none; and its exit code."""
    try:
        run = subprocess.run([claude, "plugin", "validate", "--strict", "--json", str(plugin)],
                             capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=300)
    except (OSError, subprocess.TimeoutExpired) as err:
        return None, type(err).__name__
    try:
        data = json.loads(run.stdout)
    except ValueError:
        data = None
    return (data if isinstance(data, dict) else None), run.returncode


def findings(data, root, plugin):
    """Yield (in tests, line) for each error and warning of one plugin's report."""
    for part in [data.get("manifest") or {}, *(data.get("contents") or [])]:
        file = pathlib.Path(part.get("file") or plugin)
        try:
            file = file.resolve().relative_to(root)
        except ValueError:
            pass
        in_tests = "tests" in file.parts
        for item in (part.get("errors") or []) + (part.get("warnings") or []):
            item = item if isinstance(item, dict) else {"message": str(item)}
            where = f"{file.as_posix()}: {item['path']}" if item.get("path") else file.as_posix()
            # The compiler counts the members it leaves out, and each engine counts more
            message = re.sub(r"\.\.\. \d+ more", "... more", " ".join(str(item.get("message", "")).split()))
            yield in_tests, f"{where}: {message}".rstrip()[:LINE]


def main(gap_file, root="."):
    root = pathlib.Path(root).resolve()
    claude = os.environ.get("CLAUDE_BIN", "claude")
    shipped, tests = [], {}
    for plugin in sorted(p for p in (root / "plugins").iterdir() if p.is_dir()):
        data, code = report(claude, plugin)
        if data is None:
            shipped.append(f"plugins/{plugin.name}: the validator gave no report ({code})")
            continue
        found = list(findings(data, root, plugin))
        shipped += [line for in_tests, line in found if not in_tests]
        if count := sum(in_tests for in_tests, _ in found):
            tests[plugin.name] = count
        if code != 0 and not found:
            shipped.append(f"plugins/{plugin.name}: refused without a finding ({code})")

    print(f"{len(shipped)} finding(s) in what the plugins ship")
    for line in shipped:
        print(f"  {line}")
    print(f"{sum(tests.values())} in tests, not listed"
          + "".join(f" · {name} {count}" for name, count in tests.items()))
    with open(gap_file, "a", encoding="utf-8") as gap:
        for line in shipped[:ISSUE_LINES]:
            gap.write(f"strict validation: {line}\n")
        if len(shipped) > ISSUE_LINES:
            gap.write(f"strict validation: {len(shipped) - ISSUE_LINES} more, in the run's log\n")
    return 0


if __name__ == "__main__":
    if len(sys.argv) not in (2, 3):
        sys.exit("usage: validate-latest.py <gap file> [root]")
    sys.exit(main(*sys.argv[1:]))
