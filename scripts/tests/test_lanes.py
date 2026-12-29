#!/usr/bin/env python3
"""The two lanes: quick.yml runs, on a pull request to develop, the jobs of
checks.yml that .github/select gives its paths; ci.yml runs everything, on a
promotion. What one file says and another repeats is compared here."""
import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import lanes  # noqa: E402

WORKFLOWS = ROOT / ".github/workflows"


def read(name):
    return yaml.safe_load((WORKFLOWS / name).read_text(encoding="utf-8"))


def runs(job):
    return "\n".join(step.get("run", "") for step in job["steps"])


CHECKS = read("checks.yml")
JOBS = CHECKS["jobs"]
TRACKED = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.splitlines()


class Lanes(unittest.TestCase):
    def test_a_job_is_a_line_of_the_table_and_runs_by_default(self):
        default = json.loads(CHECKS[True]["workflow_call"]["inputs"]["jobs"]["default"])
        self.assertEqual(sorted(JOBS), sorted({job for job, _ in lanes.table()}))
        self.assertEqual(sorted(JOBS), sorted(default))
        for name, job in JOBS.items():
            self.assertEqual(job["if"], "${{ contains(fromJSON(inputs.jobs), '%s') }}" % name)

    def test_the_guard_is_always_due_and_runs_this(self):
        always = [job for job, patterns in lanes.table() if "*" in patterns]
        self.assertEqual(always, ["guard"])
        self.assertIn("python3 scripts/tests/test_lanes.py", runs(JOBS["guard"]))

    def test_a_selected_job_ends_by_comparing_its_reads_with_the_table(self):
        for name, job in JOBS.items():
            if name == "guard":
                continue
            self.assertEqual(job["steps"][-1]["run"], 'python3 -I scripts/lanes.py check "$GITHUB_JOB"', name)
            self.assertEqual(runs(job).count("scripts/lanes.py start"), 1, name)

    def test_a_promotion_runs_everything_and_waits_for_it(self):
        full = read("ci.yml")["jobs"]
        self.assertEqual(full["checks"]["uses"], "./.github/workflows/checks.yml")
        self.assertNotIn("with", full["checks"])
        self.assertEqual(sorted(full["ci-main"]["needs"]), sorted(set(full) - {"ci-main"}))

    def test_what_decides_or_feeds_every_job_runs_them_all(self):
        for path in (".github/workflows/quick.yml", ".github/workflows/checks.yml", ".gitattributes", "Makefile",
                     "scripts/lanes.py", "scripts/pyproject.toml", "scripts/uv.lock"):
            self.assertIn(path, TRACKED)
            self.assertEqual(lanes.due(path), [], path)
        self.assertEqual(lanes.due("plugins/kodflow-new/skills/x/SKILL.md"), [])

    def test_the_table_sends_a_path_to_the_jobs_that_read_it(self):
        for path, jobs in {
            "README.md": ["guard"],
            "plugins/kodflow-review/skills/lint/SKILL.md": ["review"],
            "plugins/kodflow-hooks/hooks/scripts/on-tool.sh": ["hooks", "mod"],
            "plugins/kodflow-workflow/skills/plan/SKILL.md": ["guard", "hooks"],
            "plugins/kodflow-workflow/skills/hunt/SKILL.md": ["guard", "hooks", "workflow"],
            "plugins/kodflow-review/skills/review/dispatch.md": ["hooks", "review"],
            "plugins/kodflow-shell/bin/super-claude": ["shell"],
        }.items():
            self.assertIn(path, TRACKED)
            self.assertEqual(lanes.due(path), jobs, path)

    def test_every_pattern_names_a_file_of_the_tree(self):
        for job, patterns in lanes.table():
            for pattern in patterns:
                if pattern != "*":
                    self.assertTrue(any(map(lanes.regex(pattern).fullmatch, TRACKED)), "%s %s" % (job, pattern))

    # Found, not listed: a suite nobody runs is how 31 assertions once sat in the tree.
    def test_every_suite_has_a_job(self):
        text = "\n".join(map(runs, JOBS.values())) + (ROOT / "Makefile").read_text(encoding="utf-8")
        discovered = re.compile(r"scripts/tests/(test_plugin_.*|test_role_compiler|test_workflow_engine)\.py")
        self.assertIn("scripts/tests/run_plugin_tests.py", text)
        suites = [p for p in TRACKED
                  if re.fullmatch(r"plugins/[^/]+/tests/run(-tests\.sh|\.zsh)|scripts/tests/test_[^/]+", p) and not discovered.fullmatch(p)]
        self.assertGreater(len(suites), 40)
        self.assertEqual([p for p in suites if p not in text], [])


# Where a test leaves something out, and why CI does not lose it. "red in CI": the
# script fails when CI is set and the tool is missing.
SKIPS = {
    "plugins/kodflow-gamedev/tests/run-tests.sh": "red in CI",
    "plugins/kodflow-hooks/tests/coderabbit/test_covered.py": "red in CI",
    "plugins/kodflow-hooks/tests/run-tests.sh": "no node fails the suite anywhere",
    "plugins/kodflow-hooks/tests/test_host.sh": "red in CI",
    "plugins/kodflow-hooks/tests/test_tier_vectors.sh": "red in CI",
    "plugins/kodflow-hooks/tests/test_zsh_safe.sh": "red in CI",
    "plugins/kodflow-ktn/tests/pure/winpipe.spec.ts": "Windows only: parity runs it there",
    "plugins/kodflow-review/tests/run-tests.sh": "red in CI",
    "scripts/tests/smoke-hosts.sh": "plugin-smoke.yml passes --require-both",
    "scripts/tests/test_detect_project.sh": "red in CI",
    "scripts/tests/test_locate_code_home.sh": "a file system that ignores case: hooks-bash32 runs it on macOS",
    "scripts/tests/test_update_script.sh": "red in CI",
}
SKIP = re.compile(
    r"unittest\.skip|skipTest|importorskip|mark\.(skip|xfail)|\bskip: (?!true)|\b(test|it|describe|t)\.(skip|todo)\b"
    r"|(echo|printf|print)\W(?!\"==)[^|;\n]*\b(skip|SKIP|skipped)\b|^\s*if (! )?command -v ", re.M)


class Skips(unittest.TestCase):
    def test_a_test_that_can_be_left_out_is_listed(self):
        tests = [p for p in TRACKED if re.search(r"(^|/)tests/", p) and "/fixtures/" not in p
                 and p.endswith((".sh", ".zsh", ".py", ".ts", ".tsx", ".mjs")) and p != "scripts/tests/test_lanes.py"]
        found = {p for p in tests if SKIP.search((ROOT / p).read_text(encoding="utf-8"))}
        self.assertEqual(sorted(found), sorted(SKIPS))
        for path, why in SKIPS.items():
            if why == "red in CI":
                self.assertRegex((ROOT / path).read_text(encoding="utf-8"), r"\$\{CI:-\}|environ\.get\(\"CI\"\)", path)


class Patterns(unittest.TestCase):
    def test_as_select_reads_them(self):
        for pattern, path, match in (
            ("/a/**", "a/b/c", True), ("/a/**", "a", False), ("/a/", "a/b", True), ("*.md", "x/y.md", True),
            ("/*.md", "x/y.md", False), ("**/*.md", "y.md", True), ("a/**/z", "a/z", True), ("a/**/z", "a/b/c/z", True),
            ("/a/*.sh", "a/b/c.sh", False), ("/a/*.sh", "a/c.sh", True), ("a.b", "x/aXb", False), ("/a/?", "a/b", True),
        ):
            self.assertEqual(bool(lanes.regex(pattern).fullmatch(path)), match, "%s %s" % (pattern, path))


if __name__ == "__main__":
    unittest.main()
