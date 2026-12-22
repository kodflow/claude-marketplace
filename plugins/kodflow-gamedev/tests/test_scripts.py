#!/usr/bin/env python3
"""The plugin's Python scripts, against synthetic inputs only. Standard library, Python 3.9+.

    python3 -I test_scripts.py

check-constraints.py: the math of every kind on hand-built tracks, and the
exit codes (hard failure, total 0, unevaluated, malformed input).
feedback-rules.py: the hash rules-digest.sh recomputes, the section order,
and each named failure (unreadable, unknown schema, dangling, cycle, fork);
an ADR is created exclusively and never overwritten.
cache-source.py: exact, normalised, not found and fetch failures, offline; a body
cut short is fetched once more, then named (no network: an injected opener).
fetch-reference.py: magic bytes, Commons licence refusals, placement of
committable and study copies, a manifest with no timestamp.
meshy.py, with an injected transport (no network, no real key): the dry run,
bounded polling, the refusal of an undetermined licence, the key absent from
output, manifest and record, sha256 names, and inspect on a synthetic GLB.
"""
import contextlib
import email
import importlib.util
import hashlib
import io
import json
import math
import os
import pathlib
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True     # the scripts are imported from the plugin: leave no __pycache__ there
HERE = pathlib.Path(__file__).resolve().parent
SCRIPTS = HERE.parent / "skills" / "_shared" / "scripts"


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), SCRIPTS / f"{name}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


cc = load("check-constraints")
fr = load("feedback-rules")
cs = load("cache-source")
fx = load("fetch-reference")
mz = load("meshy")


def qaxis(axis, deg):
    a = math.radians(deg) / 2
    n = math.sqrt(sum(x * x for x in axis))
    return [axis[0] / n * math.sin(a), axis[1] / n * math.sin(a), axis[2] / n * math.sin(a), math.cos(a)]


def mktrack(frames, clip="c", fps=10, **kw):
    doc = {"schema_version": "pose-track/v1", "clip": clip, "fps": fps,
           "frames": [dict(f, t=i / fps) for i, f in enumerate(frames)]}
    doc.update(kw)
    return cc.Track(doc, "mem")


def C(kind, test, **kw):
    d = {"id": "x", "kind": kind, "severity": "hard", "status": "proposed",
         "observable": {"3d": True}, "rationale": "test", "test": test}
    d.update(kw)
    return d


def run_cli(mod, argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        rc = mod.main(argv)
    return rc, out.getvalue(), err.getvalue()


class Measures(unittest.TestCase):
    def series(self, c, tr):
        return cc.MEASURES[c["kind"]](tr, c, tr.window(c))

    def test_swing_twist(self):
        s, t = cc.swing_twist(qaxis([0, 1, 0], 70), [0, 1, 0])
        self.assertAlmostEqual(s, 0, 4)
        self.assertAlmostEqual(t, 70, 4)
        s, t = cc.swing_twist(qaxis([1, 0, 0], 40), [0, 1, 0])
        self.assertAlmostEqual(s, 40, 4)
        self.assertAlmostEqual(t, 0, 4)

    def test_joint_angle_relative_to_parent_and_rest(self):
        par = qaxis([0, 0, 1], 30)
        bone = cc.qmul(par, qaxis([0, 1, 0], -50))      # 50° of twist under the parent
        f = {"bones": {"p": {"p": [0, 0, 0], "q": par}, "b": {"p": [0, 1, 0], "q": bone}}}
        tr = mktrack([f, f])
        c = C("joint_angle", {"stat": "all", "min": -55, "max": -45}, bone="b", parent="p", component="twist", axis=[0, 1, 0])
        self.assertAlmostEqual(self.series(c, tr)[0][1], -50, 3)
        rest = {"bones": {"p": {"p": [0, 0, 0], "q": [0, 0, 0, 1]}, "b": {"p": [0, 1, 0], "q": qaxis([0, 1, 0], -20)}}}
        tr = mktrack([f, f], rest=rest)
        self.assertAlmostEqual(self.series(c, tr)[0][1], -30, 3)
        e = C("joint_angle", {"stat": "all", "max": 0}, bone="b", parent="p", component="euler", order="XYZ", euler_axis="y")
        self.assertAlmostEqual(self.series(e, mktrack([f, f]))[0][1], -50, 3)

    def test_frame_pose_and_vector_angle(self):
        f = {"bones": {"chest": {"p": [0, 1, 0], "q": qaxis([0, 1, 0], 90)}, "h": {"p": [1, 1, 0], "q": [0, 0, 0, 1]}}}
        tr = mktrack([f, f])
        c = C("frame_pose", {"stat": "all", "min": 0.99, "max": 1.01}, target="h", ref="chest", component="z")
        self.assertAlmostEqual(self.series(c, tr)[0][1], 1.0, 5)   # +X world is +Z in a frame yawed +90°
        o = C("frame_pose", {"stat": "all", "max": 1}, target="h", ref="chest", orientation={"axis": [1, 0, 0], "ref_axis": [1, 0, 0]})
        self.assertAlmostEqual(self.series(o, tr)[0][1], 90, 4)
        v = C("vector_angle", {"stat": "all", "max": 1}, a={"from": "chest", "to": "h"}, b={"world": [0, 1, 0]})
        self.assertAlmostEqual(self.series(v, tr)[0][1], 90, 4)
        ax = C("vector_angle", {"stat": "all", "max": 1}, a={"axis": [0, 0, 1], "of": "chest"}, b={"world": [1, 0, 0]})
        self.assertAlmostEqual(self.series(ax, tr)[0][1], 0, 4)

    def test_velocity(self):
        fr_ = [{"bones": {"r": {"p": [0, 0, 0], "q": qaxis([0, 1, 0], 9 * i)}},
                "landmarks": {"tip": [0.1 * i, 0, 0]}} for i in range(5)]
        tr = mktrack(fr_, fps=10)
        lin = C("velocity", {"stat": "max", "max": 2}, point="tip")
        self.assertTrue(all(abs(v - 1.0) < 1e-6 for _, v in self.series(lin, tr)))
        rel = C("velocity", {"stat": "max", "max": 2}, point="tip", relative_to="r")
        self.assertTrue(all(v > 0.99 for _, v in self.series(rel, tr)))
        ang = C("velocity", {"stat": "max", "max": 100}, bone="r", mode="angular")
        self.assertTrue(all(abs(v - 90) < 1e-3 for _, v in self.series(ang, tr)))

    def test_trajectory_cut_versus_thrust(self):
        arc = [{"landmarks": {"b": [0, 0, 0], "tip": [math.cos(a), math.sin(a), 0]}}
               for a in [math.radians(10 * i) for i in range(10)]]
        line = [{"landmarks": {"b": [0.1 * i, 0, 0], "tip": [0.1 * i + 1, 0, 0]}} for i in range(10)]
        cut = C("trajectory", {"stat": "mean", "min": 60}, point="tip", metric="velocity_axis_angle", blade_axis={"from": "b", "to": "tip"})
        self.assertGreater(cc.judge(None, self.series(cut, mktrack(arc)), cut["test"])[0], 80)
        self.assertLess(cc.judge(None, self.series(cut, mktrack(line)), cut["test"])[0], 1)
        ratio = C("trajectory", {"stat": "max", "max": 0.97}, point="tip", metric="chord_arc_ratio")
        self.assertAlmostEqual(self.series(ratio, mktrack(line))[0][1], 1.0, 6)
        disp = C("trajectory", {"stat": "max", "max": 10}, point="tip", metric="displacement_angle", against={"world": [1, 0, 0]})
        self.assertAlmostEqual(self.series(disp, mktrack(line))[0][1], 0, 4)

    def test_phase_offset(self):
        n = 20
        f = [{"landmarks": {"a": [0, math.sin(2 * math.pi * i / n), 0], "b": [0, -math.sin(2 * math.pi * i / n), 0]}} for i in range(n)]
        c = C("phase_offset", {"stat": "all", "min": 0.45, "max": 0.55}, a={"point": "a", "component": "y"}, b={"point": "b", "component": "y"})
        self.assertAlmostEqual(self.series(c, mktrack(f))[0][1], 0.5, 6)

    def test_handedness_sign(self):
        right = {"landmarks": {"i": [0, 0.04, 0], "p": [0, -0.04, 0], "m": [0, 0, -0.1], "w": [0, 0, 0.05],
                               "palm": [-0.02, 0, 0], "c": [0, 0, 0]}}
        left = json.loads(json.dumps(right))
        for k in left["landmarks"]:
            left["landmarks"][k][0] *= -1        # a mirror image
        c = C("handedness", {"stat": "all", "min": 0}, index="i", pinky="p", middle="m", wrist="w", palm="palm", center="c")
        self.assertEqual(self.series(c, mktrack([right]))[0][1], 1.0)
        self.assertEqual(self.series(c, mktrack([left]))[0][1], -1.0)

    def test_window_and_markers(self):
        f = [{"bones": {"x": {"p": [i, 0, 0], "q": [0, 0, 0, 1]}}} for i in range(11)]
        tr = mktrack(f, markers={"impact": 0.5})
        c = C("frame_pose", {"stat": "at", "at": "impact", "min": 0}, target="x", ref="x", window={"from": 0.4, "to": "impact"})
        self.assertEqual([i for i, _ in self.series(c, tr)], [4, 5])
        with self.assertRaises(cc.Unmeasurable):
            mktrack(f).window(C("frame_pose", {"stat": "all", "min": 0}, target="x", ref="x", window={"from": "nope"}))


class OnDisk(unittest.TestCase):
    def setUp(self):
        self.d = pathlib.Path(tempfile.mkdtemp())

    def tearDown(self):
        shutil.rmtree(self.d)

    def write(self, name, doc):
        p = self.d / name
        p.write_text(json.dumps(doc))
        return str(p)

    def base(self, constraints):
        return {"schema_version": "move-constraints/v1", "move": "m", "fps": 10, "rig_map": "r", "clip": "c",
                "constraints": constraints}

    def track(self):
        return self.write("t.json", {"schema_version": "pose-track/v1", "clip": "c", "fps": 10,
                                     "frames": [{"t": i / 10, "bones": {"a": {"p": [i, 0, 0], "q": [0, 0, 0, 1]}}} for i in range(4)]})


class Exits(OnDisk):
    def test_total_zero_fails(self):
        rc, out, _ = run_cli(cc, ["--constraints", self.write("c.json", self.base([])), "--track", self.track()])
        self.assertEqual(rc, 1)
        self.assertIn("total 0", out)

    def test_unevaluated_fails_unless_allowed(self):
        c = C("frame_pose", {"stat": "all", "max": 10}, target="missing", ref="a")
        p = self.write("c.json", self.base([c]))
        rc, out, _ = run_cli(cc, ["--constraints", p, "--track", self.track()])
        self.assertEqual(rc, 1)
        self.assertIn("0/1 evaluated", out)
        rc, _, _ = run_cli(cc, ["--constraints", p, "--track", self.track(), "--allow-unevaluated"])
        self.assertEqual(rc, 0)

    def test_soft_failure_passes_all_hard_fails(self):
        c = C("frame_pose", {"stat": "all", "max": 0.5}, target="a", ref="a", component="distance")
        c["target"] = "a"
        c2 = dict(C("trajectory", {"stat": "max", "max": 0.1}, point="a", metric="path_length"), id="y", severity="soft")
        p = self.write("c.json", self.base([c, c2]))
        rc, out, _ = run_cli(cc, ["--constraints", p, "--track", self.track(), "--json"])
        self.assertEqual(rc, 0, out)
        rc, out, _ = run_cli(cc, ["--constraints", p, "--track", self.track(), "--all-hard", "--json"])
        self.assertEqual(rc, 1)
        self.assertEqual(json.loads(out)["hard_failed"], ["y"])

    def test_malformed_is_a_usage_error(self):
        bad = self.base([{"id": "x", "kind": "telepathy"}])
        rc, _, err = run_cli(cc, ["--constraints", self.write("c.json", bad), "--track", self.track()])
        self.assertEqual(rc, 2)
        self.assertIn("unknown kind", err)
        rc, _, _ = run_cli(cc, ["--constraints", self.write("c.json", self.base([])), "--track", self.write("t.json", {"x": 1})])
        self.assertEqual(rc, 2)

    def test_view_filter_and_status(self):
        c = dict(C("frame_pose", {"stat": "all", "max": 1}, target="a", ref="a"), observable={"3d": True, "iso": False})
        c2 = dict(c, id="y", status="confirmed", observable={"3d": True, "iso": True})
        p = self.write("c.json", self.base([c, c2]))
        rc, out, _ = run_cli(cc, ["--constraints", p, "--track", self.track(), "--view", "iso", "--json"])
        self.assertEqual(json.loads(out)["total"], 1)
        rc, out, _ = run_cli(cc, ["--constraints", p, "--track", self.track(), "--status", "confirmed", "--json"])
        self.assertEqual([r["id"] for r in json.loads(out)["results"]], ["y"])


class Baseline(OnDisk):
    """Two reviews of one clip: the second says what changed since the first."""

    def review(self, constraints, *extra):
        rc, out, err = run_cli(cc, ["--constraints", self.write("c.json", self.base(constraints)),
                                    "--track", self.track(), "--json"] + list(extra))
        self.assertIn(rc, (0, 1), err)
        return rc, json.loads(out)

    def path(self, cid, top, **kw):
        return dict(C("trajectory", {"stat": "max", "max": top}, point="a", metric="path_length"),
                    id=cid, severity="soft", **kw)

    def record(self, report):
        root = self.d / "project"
        run = self.write("run.json", {"slug": "m", "agents": [], "verdict": "pending", "clip": "c"})
        rc, out, err = run_cli(fr, ["record-run", "--root", str(root), "--file", run,
                                    "--report", self.write("report.json", report)])
        self.assertEqual(rc, 0, err)
        return root.resolve() / out.strip()

    def test_the_record_keeps_the_measured_values(self):
        _, rep = self.review([self.path("x", 9), self.path("gone", 9, clip="other")])
        run = json.loads(self.record(rep).read_text())
        self.assertEqual(run["values"], {"x": 3.0})
        self.assertEqual((run["evaluated"], run["total"], run["verdict"], run["clip"]), (1, 2, "pending", "c"))
        self.assertEqual(run["constraints_sha256"], rep["constraints_sha256"])

    def test_a_new_soft_failure_is_named_and_does_not_fail_the_run(self):
        _, rep = self.review([self.path("x", 9), self.path("y", 0.1), self.path("z", 0.1)])
        run = json.loads(self.record(rep).read_text())
        run["values"].update(x=0.05, y=0.05)     # x passed and y failed at the earlier review
        run["hard_failed"], run["soft_failed"] = [], ["z"]
        now = [self.path("x", 9), self.path("y", 0.1), self.path("z", 0.1)]
        rc, rep = self.review(now, "--baseline", self.write("old.json", run))
        self.assertEqual((rc, rep["verdict"]), (0, "pass"))
        self.assertEqual((rep["newly_failed"], rep["newly_passed"]), (["y"], []))
        self.assertEqual((rep["results"][1]["previous"], rep["results"][1]["delta"]), (0.05, 2.95))
        self.assertTrue(rep["baseline"]["same_constraints"])
        run["soft_failed"] = ["x", "y", "z"]
        _, rep = self.review(now, "--baseline", self.write("old.json", run))
        self.assertEqual((rep["newly_failed"], rep["newly_passed"]), ([], ["x"]))

    def test_another_definition_is_not_compared(self):
        _, rep = self.review([self.path("x", 9), self.path("y", 9)])
        old = str(self.record(rep))
        _, rep = self.review([self.path("x", 0.1), dict(self.path("y", 9), rationale="reworded"), self.path("new", 9)],
                             "--baseline", old)
        self.assertEqual(rep["baseline"]["not_compared"], ["x", "new"])
        self.assertFalse(rep["baseline"]["same_constraints"])
        self.assertEqual((rep["newly_failed"], rep["results"][1]["delta"]), ([], 0.0))
        self.assertIsNone(rep["results"][0]["previous"])

    def test_a_record_without_values_or_a_foreign_report_is_refused(self):
        p = self.write("c.json", self.base([self.path("x", 9)]))
        rc, _, err = run_cli(cc, ["--constraints", p, "--track", self.track(),
                                  "--baseline", self.write("move.json", {"slug": "m", "agents": [], "verdict": "pending"})])
        self.assertEqual(rc, 2)
        self.assertIn("not the record of a review", err)
        rc, _, err = run_cli(fr, ["record-run", "--root", str(self.d), "--file", self.write("r.json", {
            "slug": "m", "agents": [], "verdict": "pending"}), "--report", self.write("x.json", {"schema": "other"})])
        self.assertEqual(rc, 1)
        self.assertIn("constraint-report/v1", err)


def header(**kw):
    h = {"schema": "feedback-adr/v1", "verdict": "bad", "rule": "Keep the hand steady.", "scope": ["move:run", "area:locomotion"],
         "supersedes": [], "reach": "project",
         "subject": {"spec": "docs/anim/run.md", "constraints_sha256": None, "clip": "run", "commit": "abc", "credits": []},
         "constraint": "unmeasured"}
    h.update(kw)
    return h


def adr_text(h):
    return f"# x\n\n```json\n{json.dumps(h)}\n```\n\n## Observed\n\n> words\n"


class Rules(unittest.TestCase):
    def setUp(self):
        self.root = pathlib.Path(tempfile.mkdtemp())
        self.dir = self.root / "docs/adr/feedback"
        self.dir.mkdir(parents=True)

    def tearDown(self):
        shutil.rmtree(self.root)

    def adr(self, name, h):
        (self.dir / name).write_text(adr_text(h))

    def cli(self, *argv):
        return run_cli(fr, list(argv) + ["--root", str(self.root)])

    def test_build_sections_hash_and_check(self):
        self.adr("20261030-100000-a-0001.md", header())
        meas = {"kind": "frame_pose", "measured": 0.3, "threshold": {"stat": "peak_to_peak", "max": 0.08}, "status": "confirmed"}
        self.adr("20261030-110000-b-0002.md", header(constraint=meas, verdict="good", rule="Hard one."))
        self.adr("20261030-120000-c-0003.md", header(constraint=dict(meas, status="proposed"), rule="Proposed one."))
        (self.dir / "README.md").write_text("not an ADR")
        rc, out, _ = self.cli("build")
        self.assertEqual(rc, 0)
        text = (self.dir / ".RULES.md").read_text()
        self.assertLess(text.index("## Hard"), text.index("## Proposed"))
        self.assertLess(text.index("## Proposed"), text.index("## Advisory"))
        self.assertIn("Hard one.", text.split("## Proposed")[0])
        self.assertIn(".RULES.md", (self.dir / ".gitignore").read_text())
        lines = "".join(f"{__import__('hashlib').sha256((self.dir / n).read_bytes()).hexdigest()}  {n}\n"
                        for n in sorted(p.name for p in self.dir.glob("2026*.md")))
        self.assertIn(__import__("hashlib").sha256(lines.encode()).hexdigest(), text.split("\n")[0])
        self.assertEqual(self.cli("check")[0], 0)
        self.adr("20261030-130000-d-0004.md", header())
        self.assertEqual(self.cli("check")[0], 1)

    def test_named_failures(self):
        cases = {
            "dangling": header(supersedes=["20200101-000000-gone-ffff.md"]),
            "schema": header(schema="feedback-adr/v9"),
            "verdict": header(verdict="meh"),
        }
        for what, h in cases.items():
            for p in self.dir.glob("*.md"):
                p.unlink()
            self.adr("20261030-100000-a-0001.md", h)
            rc, _, err = self.cli("build")
            self.assertEqual(rc, 1, what)
            self.assertIn("20261030-100000-a-0001.md", err, what)
        for p in self.dir.glob("*.md"):
            p.unlink()
        (self.dir / "20261030-100000-a-0001.md").write_bytes(b"\xff\xfe no header")
        rc, _, err = self.cli("build")
        self.assertEqual(rc, 1)
        self.assertIn("unreadable", err)

    def test_cycle_and_fork(self):
        a, b, c = "20261030-100000-a-0001.md", "20261030-110000-b-0002.md", "20261030-120000-c-0003.md"
        self.adr(a, header(supersedes=[b]))
        self.adr(b, header(supersedes=[a]))
        rc, _, err = self.cli("build")
        self.assertEqual(rc, 1)
        self.assertIn("cycle", err)
        self.adr(a, header())
        self.adr(b, header(supersedes=[a]))
        self.adr(c, header(supersedes=[a]))
        rc, _, err = self.cli("build")
        self.assertEqual(rc, 1)
        self.assertIn("fork", err)

    def test_supersede_drops_the_old_rule(self):
        a, b = "20261030-100000-a-0001.md", "20261030-110000-b-0002.md"
        self.adr(a, header(rule="Old rule."))
        self.adr(b, header(rule="New rule.", supersedes=[a]))
        self.cli("build")
        text = (self.dir / ".RULES.md").read_text()
        self.assertIn("New rule.", text)
        self.assertNotIn("Old rule.", text)

    def test_new_is_exclusive_and_export(self):
        tmp = pathlib.Path(tempfile.mkdtemp())
        meas = {"kind": "frame_pose", "measured": 0.3, "threshold": {"stat": "peak_to_peak", "max": 0.08},
                "status": "confirmed", "definition": {"id": "fb", "kind": "frame_pose", "clip": "run", "target": "h", "ref": "c",
                                                      "observable": {"3d": True}, "rationale": "owner", "test": {"stat": "peak_to_peak", "max": 0.08},
                                                      "severity": "soft", "status": "proposed"}}
        (tmp / "h.json").write_text(json.dumps(header(constraint=meas)))
        (tmp / "o.txt").write_text("le poing bat pendant la course\n")
        names = set()
        for _ in range(3):
            rc, out, err = self.cli("new", "--slug", "run", "--header", str(tmp / "h.json"), "--observed", str(tmp / "o.txt"))
            self.assertEqual(rc, 0, err)
            names.add(out.split("\n")[0])
        self.assertEqual(len(names), 3)
        one = (self.root / sorted(names)[0]).read_text()
        self.assertIn("> le poing bat pendant la course", one)
        (tmp / "empty.txt").write_text("  \n")
        self.assertEqual(self.cli("new", "--slug", "run", "--header", str(tmp / "h.json"), "--observed", str(tmp / "empty.txt"))[0], 1)
        rc, _, _ = self.cli("export", "--out", str(tmp / "x.json"))
        doc = json.loads((tmp / "x.json").read_text())
        self.assertEqual(len(doc["constraints"]), 3)
        self.assertTrue(all(c["severity"] == "hard" and c["status"] == "confirmed" for c in doc["constraints"]))
        self.assertEqual(len({c["id"] for c in doc["constraints"]}), 3)
        self.assertEqual(cc.structural(doc), [])
        (tmp / "run.json").write_text(json.dumps({"slug": "run", "agents": [], "verdict": "pending"}))
        rc, out, _ = self.cli("record-run", "--file", str(tmp / "run.json"))
        self.assertEqual(rc, 0)
        self.assertTrue(out.startswith("docs/anim/runs/"))
        shutil.rmtree(tmp)

    def new(self, h):
        (self.root / "h.json").write_text(json.dumps(h))
        (self.root / "o.txt").write_text("words")
        return self.cli("new", "--slug", "run", "--header", str(self.root / "h.json"), "--observed", str(self.root / "o.txt"))

    def test_new_refuses_a_second_adr_that_supersedes_the_same_one(self):
        a = "20261030-100000-a-0001.md"
        self.adr(a, header())
        self.assertEqual(self.new(header(supersedes=[a]))[0], 0)
        before = sorted(p.name for p in self.dir.iterdir())
        rc, _, err = self.new(header(supersedes=[a]))
        self.assertEqual(rc, 1)
        self.assertIn("nothing written: fork", err)
        self.assertEqual(sorted(p.name for p in self.dir.iterdir()), before)     # no file is left
        self.assertEqual(self.cli("build")[0], 0)                                # and the project is not blocked
        self.assertIn("does not exist", self.new(header(supersedes=["20200101-000000-gone-ffff.md"]))[2])

    def confirmed(self, **kw):
        test = {"stat": "peak_to_peak", "max": 0.08}
        d = {"id": "fb", "kind": "frame_pose", "clip": "run", "target": "h", "ref": "c", "observable": {"3d": True},
             "rationale": "owner", "test": test}
        d.update(kw)
        return header(constraint={"kind": "frame_pose", "measured": 0.3, "threshold": test, "status": "confirmed", "definition": d})

    def test_new_refuses_a_confirmed_constraint_no_review_can_read(self):
        bare = self.confirmed()
        bare["constraint"]["definition"] = {"id": "fb", "kind": "frame_pose", "clip": "run"}
        none = self.confirmed()
        del none["constraint"]["definition"]
        for h, why in ((bare, "missing observable"), (none, "no definition"),
                       (self.confirmed(test={"stat": "max", "max": "8 cm"}), "max is not a number"),
                       (self.confirmed(observable="3d"), "observable is not an object")):
            rc, _, err = self.new(h)
            self.assertEqual(rc, 1, why)
            self.assertIn(why, err)
            self.assertEqual(list(self.dir.iterdir()), [], why)
        self.assertEqual(self.new(self.confirmed())[0], 0)
        bare["constraint"]["status"] = "proposed"                                # a proposed one is not exported
        self.assertEqual(self.new(bare)[0], 0)

    def test_export_skips_an_unreadable_definition_by_name(self):
        bad = self.confirmed()
        del bad["constraint"]["definition"]["test"]
        self.adr("20261030-100000-a-0001.md", bad)
        self.adr("20261030-110000-b-0002.md", self.confirmed())
        rc, out, _ = self.cli("export", "--out", str(self.root / "x.json"))
        self.assertEqual(rc, 0)
        self.assertIn("exported 1 confirmed", out)
        self.assertIn("20261030-100000-a-0001.md (missing test", out)
        doc = json.loads((self.root / "x.json").read_text())
        self.assertEqual([c["source"] for c in doc["constraints"]], ["20261030-110000-b-0002.md"])
        self.assertEqual(cc.structural(doc), [])

    def test_exclusive_create_never_overwrites(self):
        p = self.dir / "20261030-100000-a-0001.md"
        p.write_text("first")
        with self.assertRaises(FileExistsError):
            fr.atomic_write(p, "second", exclusive=True)
        self.assertEqual(p.read_text(), "first")


class Sources(unittest.TestCase):
    def test_match_modes(self):
        body = '<p>Der <b>Zornhau</b> &amp; “die Lange” schlägt</p>'.encode()
        self.assertEqual(cs.match("Zornhau</b> &amp;", body), "exact")
        self.assertEqual(cs.match('zornhau & "die lange"', body), "normalised")
        self.assertEqual(cs.match("Krumphau", body), "not_found")
        self.assertEqual(cs.match("", body), "no_excerpt")

    def test_offline_run_caches_only_verified(self):
        root = pathlib.Path(tempfile.mkdtemp())
        (root / "body.html").write_text("<html>The quick <i>brown</i> fox</html>")
        bodies = {"https://ex.example/a": str(root / "body.html")}
        (root / "bodies.json").write_text(json.dumps(bodies))
        panel = {"schema": "panel-member/v1", "agent": "x", "sources": [
            {"url": "https://ex.example/a", "excerpt": "quick brown fox"},
            {"url": "https://ex.example/a", "excerpt": "lazy dog"},
            {"url": "https://ex.example/missing", "excerpt": "x"}]}
        (root / "p.json").write_text(json.dumps(panel))
        rc, out, _ = run_cli(cs, ["--root", str(root), "--panel", str(root / "p.json"), "--offline", str(root / "bodies.json"), "--json"])
        rep = json.loads(out)
        self.assertEqual([s["match_mode"] for s in rep["sources"]], ["normalised", "not_found", "fetch_failed:offline_missing"])
        self.assertEqual(rep["verified"], 1)
        self.assertEqual(len(list((root / "docs/anim/sources").glob("*.md"))), 1)
        shutil.rmtree(root)

    def test_http_is_refused(self):
        self.assertEqual(cs.fetch("http://example.com/")[0], "not_https")

    def test_a_body_cut_short_is_retried_once_then_a_named_failure(self):
        import http.client

        class Opener:
            def __init__(self, cuts):
                self.cuts, self.calls = cuts, 0

            def open(self, req, timeout=None):
                self.calls += 1
                resp = FakeResp(200, b"<p>quick brown fox</p>", url=req.full_url)
                if self.calls <= self.cuts:
                    resp.read = lambda n=-1: (_ for _ in ()).throw(http.client.IncompleteRead(b"<p>qu", 17))
                return contextlib.closing(resp)

        once = Opener(1)
        self.assertEqual(cs.fetch("https://ex.example/a", once), (200, "https://ex.example/a", b"<p>quick brown fox</p>"))
        self.assertEqual(once.calls, 2)
        always = Opener(9)
        self.assertEqual(cs.fetch("https://ex.example/a", always), ("IncompleteRead", "https://ex.example/a", None))
        self.assertEqual(always.calls, 2)
        with tempfile.TemporaryDirectory() as root:
            out = cs.entry({"url": "https://ex.example/a", "excerpt": "fox"}, "x",
                           lambda u: cs.fetch(u, Opener(9)), pathlib.Path(root), "2026-10-31")
        self.assertEqual((out["match_mode"], out["verified"]), ("fetch_failed:IncompleteRead", False))


class References(unittest.TestCase):
    PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 32

    def args(self, root, **kw):
        a = {"root": str(root), "url": "https://upload.wikimedia.org/wikipedia/commons/a/ab/Plate.png",
             "page": None, "licence_id": None, "author": None, "move": "cut", "private": False}
        a.update(kw)
        return type("A", (), a)

    def test_magic(self):
        self.assertEqual(fx.kind_of(self.PNG[:16]), "png")
        self.assertEqual(fx.kind_of(b"\xff\xd8\xff\xe0" + b"\0" * 12), "jpg")
        self.assertEqual(fx.kind_of(b"RIFF\0\0\0\0WEBPVP8 "), "webp")
        self.assertIsNone(fx.kind_of(b"<html><body>"))

    def test_commons(self):
        self.assertEqual(fx.commons_title("https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/X_y.jpg/320px-X_y.jpg", None), "File:X y.jpg")
        self.assertEqual(fx.commons_title("https://x.example/i.png", "https://commons.wikimedia.org/wiki/File:Z.png"), "File:Z.png")
        self.assertEqual(fx.file_title("https://commons.wikimedia.org/wiki/Special:FilePath/A_b.png"), "File:A b.png")
        with self.assertRaises(fx.Refused):
            fx.commons_licence({"Artist": {"value": "A"}})
        with self.assertRaises(fx.Refused):
            fx.commons_licence({"LicenseShortName": {"value": "CC BY-SA 4.0"}})
        self.assertEqual(fx.commons_licence({"LicenseShortName": {"value": "CC BY-SA 4.0"}, "Artist": {"value": "<a>Me</a>"}}), ("CC-BY-SA-4.0", "Me"))
        hidden = 'Unknown author<span style="display: none;">Unknown author</span>'
        self.assertEqual(fx.commons_licence({"LicenseShortName": {"value": "Public domain"}, "Artist": {"value": hidden}}), ("PD", "Unknown author"))
        amp = "<a href='/x'>Hill &amp; Adamson</a>,&nbsp;Dept. of Prints &lt;UK&gt;"
        self.assertEqual(fx.commons_licence({"LicenseShortName": {"value": "Public domain"}, "Artist": {"value": amp}}),
                         ("PD", "Hill & Adamson , Dept. of Prints <UK>"))

    def test_a_thumbnail_is_the_same_file(self):
        thumb = "https://thumb.wikimedia.org/wikipedia/commons/thumb/a/ab/Plate.png/1600px-Plate.png"
        self.assertEqual(fx.file_title(thumb), "File:Plate.png")
        root = pathlib.Path(tempfile.mkdtemp())
        meta = lambda title: {"LicenseShortName": {"value": "CC0"}, "Artist": {"value": "Anon"}}
        rec = fx.run(self.args(root, url=thumb, page="https://commons.wikimedia.org/wiki/File:Plate.png"),
                     getter=lambda url: (self.PNG, url), meta_getter=meta)
        self.assertTrue(rec["committable"] and rec["licence_verified"])
        with self.assertRaises(fx.Refused):   # a thumbnail of another file is still refused
            fx.run(self.args(root, url=thumb, page="https://commons.wikimedia.org/wiki/File:Other.png"),
                   getter=lambda url: (self.PNG, url), meta_getter=meta)
        shutil.rmtree(root)

    def test_confirm_needs_the_sentence_on_the_page(self):
        root = pathlib.Path(tempfile.mkdtemp())
        get = lambda url: (self.PNG, url)
        rec = fx.run(self.args(root, url="https://museum.example/i.png", page="https://museum.example/obj/1",
                               licence_id="CC0-1.0", author="M"), getter=get, meta_getter=None)
        self.assertFalse(rec["licence_verified"])
        page = lambda url, limit=0: (b"<p>Rights:  <b>Public domain</b>, open access</p>", url)
        conf = lambda **kw: type("A", (), dict({"root": str(root), "private": False, "confirm": rec["sha256"], "excerpt": "public domain, open access"}, **kw))
        with self.assertRaises(fx.Refused):
            fx.confirm(conf(excerpt="released under CC0 by the owner"), getter=page)
        with self.assertRaises(fx.Refused):
            fx.confirm(conf(excerpt="short"), getter=page)
        with self.assertRaises(fx.Refused):
            fx.confirm(conf(confirm="0" * 64), getter=page)
        man = json.loads((root / "art/reference/manifest.json").read_text())
        self.assertFalse(man["images"][0]["licence_verified"])          # nothing changed on a refusal
        done = fx.confirm(conf(), getter=page)
        self.assertTrue(done["licence_verified"])
        man = json.loads((root / "art/reference/manifest.json").read_text())
        self.assertEqual((man["images"][0]["licence_verified"], man["images"][0]["licence_excerpt"]),
                         (True, "public domain, open access"))
        shutil.rmtree(root)

    def test_confirm_reads_the_entities_of_the_page(self):
        pages = {"&#39;": b"<p>The museum&#39;s image is in the <b>public&nbsp;domain</b>. &copy; none</p>",
                 "&amp;": b"<p>Arts &amp; Crafts: public domain image</p>"}
        for ent, sentence in (("&#39;", "The museum's image is in the public domain."),
                              ("&amp;", "Arts & Crafts: public domain image"),
                              ("&amp;", "Arts &amp; Crafts: public domain image")):
            root = pathlib.Path(tempfile.mkdtemp())
            rec = fx.run(self.args(root, url="https://museum.example/i.png", page="https://museum.example/obj/1",
                                   licence_id="CC0-1.0", author="M"), getter=lambda url: (self.PNG, url), meta_getter=None)
            a = type("A", (), {"root": str(root), "private": False, "confirm": rec["sha256"], "excerpt": sentence})
            self.assertTrue(fx.confirm(a, getter=lambda url, limit=0: (pages[ent], url))["licence_verified"], sentence)
            shutil.rmtree(root)

    def test_one_image_serves_two_moves(self):
        root = pathlib.Path(tempfile.mkdtemp())
        path = root / "art/reference/manifest.json"
        entry = lambda: json.loads(path.read_text())["images"][0]
        def fetch(move, **kw):
            kw = dict({"url": "https://museum.example/i.png", "page": "https://museum.example/obj/1",
                       "licence_id": "CC0-1.0", "author": "M"}, **kw)
            return fx.run(self.args(root, move=move, **kw), getter=lambda url: (self.PNG, url), meta_getter=None)
        sha = fetch("diagonal-cut")["sha256"]
        fx.confirm(type("A", (), {"root": str(root), "private": False, "confirm": sha, "excerpt": "public domain, open access"}),
                   getter=lambda url, limit=0: (b"<p>Public domain, open access</p>", url))
        fetch("run-guard")
        self.assertEqual((entry()["moves"], entry()["licence_verified"], entry()["licence_excerpt"]),
                         (["diagonal-cut", "run-guard"], True, "public domain, open access"))
        cli = lambda *argv: run_cli(fx, ["--root", str(root)] + list(argv))     # --keep downloads nothing
        self.assertEqual(cli("--keep", sha, "--move", "sword-grip")[0], 0)
        self.assertEqual(entry()["moves"], ["diagonal-cut", "run-guard", "sword-grip"])
        self.assertTrue(entry()["licence_verified"])
        self.assertEqual(cli("--keep", sha)[0], 1)
        self.assertEqual(cli("--keep", "0" * 64, "--move", "x")[0], 1)
        fetch("run-guard", licence_id="CC-BY-4.0")                              # another licence: to be confirmed again
        self.assertFalse(entry()["licence_verified"])
        self.assertNotIn("licence_excerpt", entry())
        self.assertEqual(len(entry()["moves"]), 3)
        old = dict(entry(), move="diagonal-cut")                                # an entry written with a single move
        del old["moves"]
        path.write_text(json.dumps({"images": [old]}))
        cli("--keep", sha, "--move", "run-guard")
        self.assertEqual((entry()["moves"], "move" in entry()), (["diagonal-cut", "run-guard"], False))
        (path.parent / old["file"]).unlink()
        self.assertEqual(cli("--keep", sha, "--move", "x")[0], 1)
        shutil.rmtree(root)

    def test_private_selects_the_study_copy(self):
        root = pathlib.Path(tempfile.mkdtemp())
        for private in (False, True):
            rec = fx.run(self.args(root, url="https://museum.example/i.png", page="https://museum.example/obj/1",
                                   licence_id="CC0-1.0", author="M", private=private),
                         getter=lambda url: (self.PNG, url), meta_getter=None)
        entry = lambda d: json.loads((root / d / "manifest.json").read_text())["images"][0]
        conf = type("A", (), {"root": str(root), "confirm": rec["sha256"], "private": True,
                              "excerpt": "public domain, open access"})
        fx.confirm(conf, getter=lambda url, limit=0: (b"<p>Public domain, open access</p>", url))
        self.assertEqual((entry(".cache/anim-ref")["licence_verified"], entry("art/reference")["licence_verified"]),
                         (True, False))
        self.assertEqual(run_cli(fx, ["--root", str(root), "--keep", rec["sha256"], "--move", "x", "--private"])[0], 0)
        self.assertEqual((entry(".cache/anim-ref")["moves"], entry("art/reference")["moves"]), (["cut", "x"], ["cut"]))
        shutil.rmtree(root)

    def test_confirm_decodes_the_charset_of_the_page(self):
        text = "Image du mus\u00e9e, domaine public"
        cases = [(("<p>%s</p>" % text).encode("latin-1"), "ISO-8859-1"),
                 (('<meta charset="iso-8859-1"><p>%s</p>' % text).encode("latin-1"), None),
                 (('<meta http-equiv="Content-Type" content="text/html; charset=windows-1252"><p>%s</p>' % text).encode("cp1252"), None),
                 (("<p>%s</p>" % text).encode("utf-8"), None),
                 (("<p>%s</p>" % text).encode("utf-8"), "no-such-charset")]
        for data, charset in cases:
            body = fx.Body(data)
            body.charset = charset
            self.assertIn(text, fx.page_text(body), (data, charset))

    def test_get_keeps_the_charset_of_the_response(self):
        class Resp(io.BytesIO):
            status = 200
            headers = email.message_from_string("Content-Type: text/html; charset=ISO-8859-1\n\n")
            geturl = lambda self: "https://museum.example/obj/1"
        opener = type("O", (), {"open": lambda self, req, timeout: Resp(b"<p>mus\xe9e</p>")})()
        with mock.patch.object(fx.urllib.request, "build_opener", lambda *h: opener):
            body, _ = fx.get("https://museum.example/obj/1")
        self.assertEqual(fx.page_text(body), "<p>mus\u00e9e</p>")

    def test_placement(self):
        root = pathlib.Path(tempfile.mkdtemp())
        get = lambda url: (self.PNG, url)
        meta = lambda title: {"LicenseShortName": {"value": "CC0"}, "Artist": {"value": "Anon"}}
        rec = fx.run(self.args(root), getter=get, meta_getter=meta)
        self.assertTrue(rec["committable"] and rec["licence_verified"])
        self.assertTrue((root / "art/reference" / rec["file"]).is_file())
        self.assertTrue((root / "art/reference/.gdignore").is_file())
        nc = lambda title: {"LicenseShortName": {"value": "CC BY-NC-SA 4.0"}, "Artist": {"value": "Anon"}}
        rec2 = fx.run(self.args(root), getter=get, meta_getter=nc)
        self.assertFalse(rec2["committable"])
        self.assertEqual((root / ".cache/anim-ref/.gitignore").read_text(), "*\n")
        with self.assertRaises(fx.Refused):
            fx.run(self.args(root, url="https://museum.example/i.png"), getter=get, meta_getter=meta)
        with self.assertRaises(fx.Refused):   # a Commons page cannot license another host's bytes
            fx.run(self.args(root, url="https://museum.example/i.png", page="https://commons.wikimedia.org/wiki/File:Plate.png"),
                   getter=get, meta_getter=meta)
        with self.assertRaises(fx.Refused):   # nor another Commons file's
            fx.run(self.args(root, page="https://commons.wikimedia.org/wiki/File:Other.png"), getter=get, meta_getter=meta)
        rec3 = fx.run(self.args(root, url="https://museum.example/i.png", licence_id="CC0-1.0", author="M"), getter=get, meta_getter=meta)
        self.assertFalse(rec3["licence_verified"])
        man = (root / "art/reference/manifest.json").read_text()
        self.assertNotRegex(man, r"20[0-9]{2}-[0-9]{2}-[0-9]{2}")
        with self.assertRaises(fx.Refused):
            fx.run(self.args(root), getter=lambda u: (b"<html>", u), meta_getter=meta)
        with self.assertRaises(fx.Refused):
            fx.get("http://example.com/x.png")
        shutil.rmtree(root)


class DirectorAnswer(OnDisk):
    CONSTRAINTS = '{"schema_version": "move-constraints/v1",\n  "constraints": [{"test": {"max": 40.50, "min": 1e1}}]}'
    SPEC = "# cut\n\nGuard \u00e9 \"high\".\n"

    def answer(self):
        return ('{"schema": "director/v1", "status": "ok", "spec_markdown": %s, "constraints": %s}'
                % (json.dumps(self.SPEC), self.CONSTRAINTS))

    def test_both_outputs_are_written_unchanged(self):
        da = load("director-answer")
        plain = self.answer()
        fenced = "Here {is} it:\n```json\n" + plain + "\n```\nagentId: x"
        blocks = json.dumps([{"type": "text", "text": fenced}])
        for name, text in (("plain", plain), ("fenced", fenced), ("blocks", blocks)):
            d = pathlib.Path(tempfile.mkdtemp())
            (d / "a.txt").write_text(text, encoding="utf-8")
            argv = ["--answer", str(d / "a.txt"), "--constraints", str(d / "c.json"), "--spec", str(d / "s.md")]
            self.assertEqual(run_cli(da, argv)[0], 0, name)
            self.assertEqual((d / "c.json").read_bytes().decode(), self.CONSTRAINTS + "\n", name)
            self.assertEqual((d / "s.md").read_bytes().decode("utf-8"), self.SPEC, name)
            shutil.rmtree(d)

    def test_an_answer_without_them_writes_nothing(self):
        da = load("director-answer")
        d = pathlib.Path(tempfile.mkdtemp())
        (d / "a.txt").write_text('{"schema": "director/v1", "status": "refused"}', encoding="utf-8")
        argv = ["--answer", str(d / "a.txt"), "--constraints", str(d / "c.json"), "--spec", str(d / "s.md")]
        self.assertEqual(run_cli(da, argv)[0], 1)
        self.assertEqual([p.name for p in d.iterdir()], ["a.txt"])
        shutil.rmtree(d)


class Coverage(unittest.TestCase):
    """The coverage rule: reference-defects.json, held by check-constraints.py --coverage only."""

    def setUp(self):
        self.root = pathlib.Path(tempfile.mkdtemp())
        self.src = self.root / "docs/anim/sources"
        self.src.mkdir(parents=True)
        self.good = "a" * 64
        self.bad = "b" * 64
        for sha, mode in ((self.good, "exact"), (self.bad, "not_found")):
            (self.src / f"{sha}.md").write_text(f"```json\n{json.dumps({'sha256': sha, 'match_mode': mode})}\n```\n")
        self.dirs = [str(self.src)]
        rig = {"bones": {n: n for n in ("chest", "upper_arm.R", "forearm.R", "hand.R")},
               "props": {"blade": "Sword"},
               "landmarks": {"blade.tip": {"node": "Sword"}, "blade.base": {"node": "Sword"},
                             "palm.R": {"node": "hand.R"}, "index.base.R": {"node": "hand.R"},
                             "pinky.base.R": {"node": "hand.R"}, "middle.base.R": {"node": "hand.R"},
                             "wrist.R": {"node": "hand.R"}, "hand.center.R": {"node": "hand.R"}},
               "clips": {"attack": {"markers": ["coil", "contact", "end"]}}}
        (self.root / "docs/anim/rig-map.json").write_text(json.dumps(rig))

    def tearDown(self):
        shutil.rmtree(self.root)

    def project(self, doc):
        return cc.load_project(str(self.root), doc)

    def faults(self, doc):
        return cc.coverage(doc, self.dirs, self.project(doc))

    def carry(self, **kw):
        d = dict(id="carry", clip="run", point="hand.R", relative_to="chest")
        d.update(kw)
        return C("velocity", {"stat": "max", "max": 0.6}, **d)

    def cut(self, **kw):
        d = dict(id="cut", clip="attack", point="blade.tip", metric="velocity_axis_angle",
                 blade_axis={"from": "blade.base", "to": "blade.tip"}, window={"from": "coil", "to": "contact"})
        d.update(kw)
        return C("trajectory", d.pop("test", {"stat": "mean", "min": 45}), **d)

    def pronation(self, **kw):
        d = dict(id="hand", clip="attack", bone="forearm.R", parent="upper_arm.R", component="twist", axis=[0, 1, 0])
        d.update(kw)
        return C("joint_angle", {"stat": "all", "max": 87}, **d)

    def doc(self, cov, weapon="sword", sev="hard", src=None, constraints=None):
        cs_ = constraints or [self.carry(), self.cut(), self.pronation()]
        for c in cs_:
            c.update(severity=sev, source=src or self.good)
        return {"schema_version": "move-constraints/v1", "move": "m", "fps": 30, "rig_map": "docs/anim/rig-map.json",
                "clip": "attack", "weapon": weapon, "constraints": cs_, "coverage": cov}

    def full(self):
        return {"locomotion-carry": {"constraints": ["carry"]}, "cut-reads-as-thrust": {"constraints": ["cut"]},
                "hand-reads-as-other-hand": {"constraints": ["hand"]}}

    def test_passes_when_every_defect_is_covered_or_excused(self):
        self.assertEqual(self.faults(self.doc(self.full())), [])
        excused = dict(self.full(), **{"cut-reads-as-thrust": {"not_applicable": "no cut in this move"}})
        self.assertEqual(self.faults(self.doc(excused)), [])

    def test_refusals(self):
        cov = self.full()
        self.assertTrue(self.faults(self.doc(cov, sev="soft")))                      # soft never covers
        self.assertTrue(self.faults(self.doc(cov, src=self.bad)))                    # unverified source
        self.assertTrue(self.faults(self.doc(cov, src="see I.33")))                  # no sha256
        miss = dict(cov); del miss["locomotion-carry"]
        self.assertTrue(self.faults(self.doc(miss)))                                  # a defect left out
        armed = dict(cov, **{"hand-reads-as-other-hand": {"not_applicable": "no hand"}})
        self.assertTrue(any("armed" in f for f in self.faults(self.doc(armed))))     # required when armed
        self.assertEqual(self.faults(self.doc(armed, weapon="none")), [])            # but not unarmed
        ghost = dict(cov, **{"locomotion-carry": {"constraints": ["nope"]}})
        self.assertTrue(self.faults(self.doc(ghost)))                                 # unknown id
        doc = self.doc(cov); del doc["coverage"]
        self.assertTrue(self.faults(doc))                                             # no map at all

    def test_a_constraint_on_an_undeclared_marker_does_not_cover(self):
        # The cut constraints of the evaluation opened their window on a marker the clip lacks.
        doc = self.doc(self.full(), constraints=[self.carry(), self.cut(window={"from": "guardia_alta", "to": "contact"}),
                                                 self.pronation()])
        f = [x for x in self.faults(doc) if x.startswith("cut-reads-as-thrust")]
        self.assertTrue(any("'guardia_alta'" in x and "rig_map_gaps" in x for x in f), f)
        doc = self.doc(self.full(), constraints=[self.carry(), self.cut(window=None, test={"stat": "at", "at": "impact", "min": 45}),
                                                 self.pronation()])
        self.assertTrue(any("'impact'" in x for x in self.faults(doc)))               # a marker in the test, too

    def test_a_constraint_on_an_unmapped_name_or_clip_does_not_cover(self):
        doc = self.doc(self.full(), constraints=[self.carry(relative_to="spine.03"), self.cut(), self.pronation()])
        f = self.faults(doc)
        self.assertTrue(any("'spine.03'" in x and "rig_map_gaps" in x for x in f), f)
        (self.root / "docs/anim/sampling.json").write_text(json.dumps({"moves": {"m": {"clips": ["attack"]}}}))
        f = self.faults(self.doc(self.full()))
        self.assertTrue(any(x.startswith("locomotion-carry") and "'run'" in x for x in f), f)
        (self.root / "docs/anim/rig-map.json").unlink()
        self.assertTrue(any("unreadable" in x for x in self.faults(self.doc(self.full()))))

    def test_a_sign_test_does_not_cover_the_hand(self):
        # The evaluation's hand was "covered" by handedness and fingers_wrap, which a pronated hand passes.
        sign = C("handedness", {"stat": "all", "min": 0}, id="sign", clip="attack", index="index.base.R",
                 pinky="pinky.base.R", middle="middle.base.R", wrist="wrist.R", palm="palm.R", center="hand.center.R")
        doc = self.doc(dict(self.full(), **{"hand-reads-as-other-hand": {"constraints": ["sign"]}}),
                       constraints=[self.carry(), self.cut(), sign])
        f = self.faults(doc)
        self.assertTrue(any(x.startswith("hand-reads-as-other-hand: sign (handedness) does not measure") for x in f), f)
        elbow = self.pronation(bone="upper_arm.R", parent="chest")
        doc = self.doc(self.full(), constraints=[self.carry(), self.cut(), elbow])
        self.assertTrue(any("does not measure" in x for x in self.faults(doc)))       # a rotation, but not the forearm's

    def test_a_position_does_not_cover_the_carry(self):
        # A hand ahead of the chest is a side, not the beating: stability or speed in the chest's frame is.
        ahead = C("frame_pose", {"stat": "all", "min": 0}, id="carry", clip="run", target="hand.R", ref="chest", component="z")
        f = self.faults(self.doc(self.full(), constraints=[ahead, self.cut(), self.pronation()]))
        self.assertTrue(any(x.startswith("locomotion-carry: carry (frame_pose) does not measure") for x in f), f)
        steady = C("frame_pose", {"stat": "peak_to_peak", "max": 0.08}, id="carry", clip="run", target="hand.R", ref="chest")
        self.assertEqual(self.faults(self.doc(self.full(), constraints=[steady, self.cut(), self.pronation()])), [])
        world = self.carry(); del world["relative_to"]
        self.assertTrue(self.faults(self.doc(self.full(), constraints=[world, self.cut(), self.pronation()])))

    def test_each_move_covers_its_own_defects(self):
        for why in ("covered by run-guard", "see diagonal-cut", "handled in another move"):
            cov = dict(self.full(), **{"locomotion-carry": {"not_applicable": why}})
            self.assertTrue(any("defers to another move" in x for x in self.faults(self.doc(cov))), why)

    def test_the_catalogue_names_known_kinds(self):
        cat = json.loads((SCRIPTS.parent / "reference-defects.json").read_text())
        for d in cat["defects"]:
            self.assertTrue(d["natures"], d["id"])
            for n in d["natures"]:
                self.assertIn(n["kind"], cc.KINDS)
                self.assertTrue(n["label"])

    def test_cli_coverage_only(self):
        p = self.root / "c.json"
        p.write_text(json.dumps(self.doc(self.full())))
        rc, out, _ = run_cli(cc, ["--constraints", str(p), "--coverage", "--root", str(self.root)])
        self.assertEqual(rc, 0, out)
        p.write_text(json.dumps(self.doc(self.full(), sev="soft")))
        rc, out, _ = run_cli(cc, ["--constraints", str(p), "--coverage", "--root", str(self.root)])
        self.assertEqual(rc, 1)
        self.assertIn("soft", out)


class FakeResp:
    def __init__(self, status, body=b"", headers=None, url="https://api.meshy.ai/x"):
        self.status, self._body, self.headers, self._url = status, io.BytesIO(body), headers or {}, url

    def read(self, n=-1):
        return self._body.read(n)

    def geturl(self):
        return self._url

    def close(self):
        pass


class FakeMeshy:
    """api.meshy.ai and its asset host, in memory. Records every request it is sent.
    Creates and reads answer on /openapi/v2 only, with the v2 task object."""
    GLB = b"glTF" + struct.pack("<II", 2, 0) + b"\0" * 40

    def __init__(self, statuses=("SUCCEEDED",), retry_after="2", leak=False, output=None):
        self.statuses, self.retry_after, self.leak, self.seen = list(statuses), retry_after, leak, []
        self.output = output or {
            "model_urls": {"glb": "https://assets.meshy.ai/t/model.glb?Expires=1&Signature=s",
                           "fbx": "https://assets.meshy.ai/t/model.fbx?Expires=1"},
            "thumbnail_url": "https://assets.meshy.ai/t/preview.png?Expires=1", "thumbnail_urls": None,
            "texture_urls": [{"base_color": "https://assets.meshy.ai/t/texture_0.png?Expires=1", "metallic": None}]}

    def __call__(self, req, timeout):
        url, auth = req.full_url, req.get_header("Authorization")
        self.seen.append((req.get_method(), url, auth))
        if url.startswith("https://assets.meshy.ai/"):
            return FakeResp(200, self.GLB, url=url)
        if req.get_method() == "POST":
            if self.leak:     # a server that echoes the header back must not get the key printed
                return FakeResp(400, json.dumps({"message": f"bad {auth}"}).encode())
            if "/openapi/v2/" not in url:
                return FakeResp(404, b'{"type": "not_found", "code": "route_not_found", "message": "NoMatchingRoute"}')
            self.body = json.loads(req.data)
            return FakeResp(202, json.dumps({"id": "task-1", "type": url.rsplit("/", 1)[1], "status": "PENDING", "progress": 0,
                                             "task_error": None, "input": self.body, "output": None}).encode())
        if url.endswith("/openapi/v2/balance"):
            return FakeResp(200, b'{"balance": 120, "monthly_credits": 20, "permanent_credits": 100}')
        if "/openapi/v2/tasks?" in url:
            # The same prompt twice on one day: only the time tells the attempt from the older task.
            return FakeResp(200, json.dumps({"data": [
                {"id": "task-9", "status": "IN_PROGRESS", "created_at": 1793448060000, "input": {"prompt": "a bronze kopis"}},
                {"id": "task-8", "status": "SUCCEEDED", "created_at": 1793444400000, "input": {"prompt": "a bronze kopis"}}],
                "has_more": False}).encode())
        if "/openapi/v2/tasks/" not in url:
            return FakeResp(404, b'{"message": "no such route"}')
        st = self.statuses.pop(0) if len(self.statuses) > 1 else self.statuses[0]
        if st == 503:
            return FakeResp(503, b"", {"Retry-After": "1"})
        task = {"id": "task-1", "type": "text-to-3d", "status": st, "progress": 100 if st == "SUCCEEDED" else 40,
                "created_at": 1793448000000, "expires_at": None, "preceding_tasks": 0, "consumed_credits": 15,
                "task_error": {"code": "invalid_input", "message": "boom"} if st == "FAILED" else None,
                "input": {"prompt": "a kopis, as sent", "texture_model": "meshy-7"},
                "output": self.output if st == "SUCCEEDED" else None}
        return FakeResp(200, json.dumps(task).encode(), {"Retry-After": self.retry_after})


class Meshy(unittest.TestCase):
    KEY = "msy_TESTKEY_0123456789abcdef"

    def setUp(self):
        self.root = pathlib.Path(tempfile.mkdtemp())
        self.params = self.root / "req.json"
        self.params.write_text(json.dumps({"prompt": "a bronze kopis, game asset", "ai_model": "meshy-t2.5",
                                           "target_polycount": 8000, "texture_model": "meshy-7"}))
        self.env = os.environ.get("MESHY_API_KEY")
        os.environ["MESHY_API_KEY"] = self.KEY
        self.t = [0.0]

    def tearDown(self):
        shutil.rmtree(self.root)
        if self.env is None:
            os.environ.pop("MESHY_API_KEY", None)
        else:
            os.environ["MESHY_API_KEY"] = self.env

    def clock(self):
        return self.t[0]

    def sleep(self, s):
        self.t[0] += s

    def cli(self, argv, fake):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            rc = mz.main(argv, opener=fake, clock=self.clock, sleep=self.sleep)
        return rc, out.getvalue(), err.getvalue()

    def everything_written(self):
        return "".join(p.read_text(errors="replace") for p in self.root.rglob("*") if p.is_file() and p != self.params)

    def test_dry_run_sends_nothing_and_needs_no_key(self):
        os.environ.pop("MESHY_API_KEY")
        fake = FakeMeshy()
        rc, out, err = self.cli(["create", "--endpoint", "text-to-3d", "--params", str(self.params), "--dry-run"], fake)
        self.assertEqual(rc, 0, err)
        self.assertEqual(fake.seen, [])
        doc = json.loads(out)
        self.assertEqual(doc["url"], "https://api.meshy.ai/openapi/v2/text-to-3d")
        self.assertEqual(doc["body"]["target_polycount"], 8000)
        self.assertEqual(doc["credits"], 15)
        self.assertEqual(doc["headers"]["Authorization"], "Bearer ***")
        self.assertFalse((self.root / ".cache").exists())

    def test_no_key_no_call(self):
        os.environ.pop("MESHY_API_KEY")
        fake = FakeMeshy()
        rc, _, err = self.cli(["create", "--endpoint", "text-to-3d", "--params", str(self.params)], fake)
        self.assertEqual((rc, fake.seen), (1, []))
        self.assertIn("MESHY_API_KEY", err)

    def test_key_is_not_an_option_nor_a_parameter(self):
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
            mz.main(["create", "--endpoint", "text-to-3d", "--params", str(self.params), "--api-key", "x"])
        self.params.write_text(json.dumps({"prompt": "x", "api_key": "x"}))
        rc, _, err = self.cli(["create", "--endpoint", "text-to-3d", "--params", str(self.params)], FakeMeshy())
        self.assertEqual(rc, 1)

    def test_polling_waits_retry_after_and_times_out(self):
        fake = FakeMeshy(statuses=("IN_PROGRESS",), retry_after="7")
        client = mz.Client(self.KEY, fake)
        with self.assertRaises(mz.StillRunning) as e:
            mz.wait(client, "text-to-3d", "task-1", max_wait=30, clock=self.clock, sleep=self.sleep)
        self.assertIn("task-1", str(e.exception))
        self.assertEqual(self.t[0], 30)                        # bounded: never past max_wait
        self.assertEqual(len(fake.seen), 6)                    # polls at 0, 7, 14, 21, 28, 30
        self.assertTrue(all(m == "GET" for m, _, _ in fake.seen))  # never a second create

    def test_polling_survives_503_and_ends_on_success_or_failure(self):
        fake = FakeMeshy(statuses=(503, "PENDING", "IN_PROGRESS", "SUCCEEDED"))
        task = mz.wait(mz.Client(self.KEY, fake), "text-to-3d", "task-1", max_wait=600, clock=self.clock, sleep=self.sleep)
        self.assertEqual(task["status"], "SUCCEEDED")
        self.assertEqual({u for _, u, _ in fake.seen}, {"https://api.meshy.ai/openapi/v2/tasks/task-1"})
        with self.assertRaises(mz.Refused) as e:
            mz.wait(mz.Client(self.KEY, FakeMeshy(statuses=("FAILED",))), "text-to-3d", "task-1", 60, self.clock, self.sleep)
        self.assertIn("boom", str(e.exception))
        rc, _, err = self.cli(["wait", "--endpoint", "text-to-3d", "--task-id", "task-1", "--max-wait", "10"],
                              FakeMeshy(statuses=("IN_PROGRESS",)))
        self.assertEqual(rc, 3, err)
        self.assertIn("do not create it again", err)

    def test_list_and_balance_only_read(self):
        fake = FakeMeshy()
        rc, out, err = self.cli(["list", "--endpoint", "rigging", "--limit", "5"], fake)
        self.assertEqual(rc, 0, err)
        self.assertEqual([(t["task_id"], t["created"], t["prompt"]) for t in json.loads(out)["tasks"]],
                         [("task-9", "2026-10-31T12:01:00Z", "a bronze kopis"), ("task-8", "2026-10-31T11:00:00Z", "a bronze kopis")])
        self.assertEqual(fake.seen[0][:2], ("GET", "https://api.meshy.ai/openapi/v2/tasks?type=rig&page_size=5&sort_by=-created_at"))
        rc, out, err = self.cli(["balance"], fake)
        self.assertEqual((rc, json.loads(out)["balance"]), (0, 120), err)
        self.assertEqual({m for m, _, _ in fake.seen}, {"GET"})
        os.environ.pop("MESHY_API_KEY")
        self.assertEqual(self.cli(["balance"], FakeMeshy())[0], 1)       # no key, no call
        os.environ["MESHY_API_KEY"] = self.KEY
        self.assertEqual(self.cli(["list", "--endpoint", "remesh"], lambda r, t: FakeResp(401, b'{"message": "no"}'))[0], 1)

    def test_the_documented_example_of_each_endpoint(self):
        examples = json.loads((HERE / "fixtures/meshy-v2.json").read_text())["examples"]
        self.assertEqual(sorted(examples), sorted(mz.ENDPOINTS))
        for name, e in examples.items():
            task = e["task"]
            self.params.write_text(json.dumps(task["input"]))
            fake = FakeMeshy(output=task["output"])
            args = ["create", "--endpoint", name, "--params", str(self.params), "--root", str(self.root)]
            rc, out, err = self.cli(args + ["--dry-run"], fake)
            self.assertEqual((rc, fake.seen), (0, []), err)
            self.assertEqual(json.loads(out)["credits"], task["consumed_credits"], name)      # the price shown is the one charged
            rc, out, err = self.cli(args, fake)
            self.assertEqual((rc, json.loads(out)["task_id"]), (0, "task-1"), err)            # `id`, not v1's `result`
            self.assertEqual((fake.seen[0][:2], fake.body), (("POST", f"https://api.meshy.ai/openapi/v2/{name}"), task["input"]))
            self.assertEqual(mz.LIST_TYPES[name], task["type"])
            rc, out, err = self.cli(["wait", "--endpoint", name, "--task-id", "task-1"], fake)
            urls = [v for k, v in task["output"].items() if k.endswith("_url") and v and "thumbnail" not in k]
            for group in [task["output"].get("model_urls"), task["output"].get("basic_animations")] + (task["output"].get("texture_urls") or []):
                urls += [u for u in (group or {}).values() if u]
            self.assertEqual(len(json.loads(out)["outputs"]), len(urls), name)                # every file, no preview picture
        self.assertFalse(any("/openapi/v1" in p for p in mz.ENDPOINTS.values()))

    def test_the_price_follows_the_request(self):
        img, tex = {"image_url": "https://x.example/i.png"}, {"texture_model": "meshy-7"}
        for name, params, price in (
                ("text-to-3d", {"should_texture": False}, 20), ("text-to-3d", {"should_texture": False, "ai_model": "meshy-t2.5"}, 5),
                ("text-to-3d", dict(tex, texture_resolution="8k", ai_model="meshy-t3-preview"), 25),
                ("image-to-3d", dict(img, **tex, ai_model="meshy-smart-topology-latest"), 20),
                ("image-to-3d", dict(img, texture_model="meshy-n1", ai_model="meshy-t2.5"), 15),
                ("image-to-3d", dict(img, **tex, geometry_resolution="2k", add_low_poly=True), 45),
                ("image-to-3d", dict(img, should_texture=False, texture_resolution="8k"), 20),
                ("multi-image-to-3d", dict(tex, ai_model="meshy-6-lite", texture_resolution="4k"), 15),
                ("multi-image-to-3d", dict(tex, ai_model="meshy-t2.5"), None), ("image-to-3d", dict(img, **tex, ai_model="meshy-9"), None),
                ("retexture", dict(tex, texture_resolution="8k"), 15), ("animations", {"action_ids": [0, 28, 30]}, 9),
                ("animations", {"motion_task_id": "m"}, 3)):
            self.assertEqual(mz.credits_of(name, params), price, (name, params))

    def test_a_request_written_for_v1_is_refused_before_any_call(self):
        for name, params, word in (
                ("text-to-3d", {"mode": "preview", "prompt": "x"}, "should_texture"),
                ("text-to-3d", {"mode": "refine", "preview_task_id": "t"}, "retexture"),
                ("image-to-3d", {"image_url": "https://x.example/i.png", "model_type": "smart-topology", "texture_model": "meshy-7"}, "ai_model"),
                ("image-to-3d", {"image_url": "https://x.example/i.png"}, "texture_model"),
                ("retexture", {"input_task_id": "t", "text_style_prompt": "bronze", "texture_model": "meshy-7"}, "texture_prompt"),
                ("retexture", {"input_task_id": "t", "texture_prompt": "bronze", "ai_model": "meshy-7"}, "texture_model"),
                ("remesh", {"input_task_id": "t", "resize_height": None}, "resize_height")):
            self.params.write_text(json.dumps(params))
            for extra in ([], ["--dry-run"]):
                fake = FakeMeshy()
                rc, _, err = self.cli(["create", "--endpoint", name, "--params", str(self.params), "--root", str(self.root)] + extra, fake)
                self.assertEqual((rc, fake.seen), (1, []), params)
                self.assertIn(word, err)

    def test_a_low_poly_model_is_one_of_the_files(self):
        low = {"id": "task-2", "status": "SUCCEEDED", "model_urls": {"glb": "https://assets.meshy.ai/t/low.glb"}, "task_error": None}
        self.assertEqual([lab for lab, _ in mz.outputs({"output": dict(FakeMeshy().output, low_poly=low)})],
                         ["model_urls.fbx", "model_urls.glb", "low_poly.glb", "texture_urls.0.base_color"])
        self.assertEqual(mz.outputs({"output": {"low_poly": dict(low, status="FAILED", model_urls=None)}}), [])

    def test_a_request_with_no_known_price_is_refused_before_any_call(self):
        self.params.write_text(json.dumps({"prompt": "x", "ai_model": "meshy-99", "texture_model": "meshy-7"}))
        for argv in (["create"], ["run", "--plan", "pro", "--asset", "kopis"]):
            fake = FakeMeshy()
            argv = argv + ["--endpoint", "text-to-3d", "--params", str(self.params), "--root", str(self.root)]
            rc, _, err = self.cli(argv, fake)
            self.assertEqual((rc, fake.seen), (1, []), err)
            self.assertIn("no known price", err)
            rc, out, err = self.cli(argv + ["--dry-run"], fake)
            self.assertEqual((rc, json.loads(out)["credits"], fake.seen), (0, None, []), err)

    def test_a_create_with_no_answer_points_to_list(self):
        def down(req, timeout):
            raise OSError("timed out")
        rc, _, err = self.cli(["create", "--endpoint", "text-to-3d", "--params", str(self.params)], down)
        self.assertEqual(rc, 1)
        self.assertIn("list --endpoint text-to-3d", err)
        self.assertRegex(err, r"sent at 20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z")      # the time to compare the list with
        rc, _, err = self.cli(["create", "--endpoint", "text-to-3d", "--params", str(self.params)], lambda r, t: FakeResp(502))
        self.assertEqual(rc, 1)
        self.assertRegex(err, r"sent at 20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z, answered status 502")

    def test_key_says_set_or_missing_never_its_value(self):
        fake = FakeMeshy()
        self.assertEqual(self.cli(["key"], fake), (0, "key: set\n", ""))
        os.environ.pop("MESHY_API_KEY")
        self.assertEqual(self.cli(["key"], fake), (1, "key: missing\n", ""))
        self.assertEqual(fake.seen, [])

    def test_the_files_of_a_rig_and_of_an_animation(self):
        host = "https://assets.meshy.ai/t/"
        rig = {"rigged_character_glb_url": host + "r.glb", "rigged_character_fbx_url": None,
               "basic_animations": {"walking_glb_url": host + "w.glb", "running_fbx_url": None}}
        self.assertEqual([lab for lab, _ in mz.outputs({"output": rig})],
                         ["result.basic_animations.walking_glb_url", "result.rigged_character_glb_url"])
        anim = {"animation_glb_url": host + "a.glb", "animation_fbx_url": None, "processed_usdz_url": None}
        self.assertEqual([lab for lab, _ in mz.outputs({"output": anim})], ["result.animation_glb_url"])
        self.assertEqual(mz.outputs({"output": None}), [])
        rc, out, err = self.cli(["wait", "--endpoint", "text-to-3d", "--task-id", "task-1"], FakeMeshy())
        self.assertEqual((rc, json.loads(out)["outputs"]),
                         (0, ["model_urls.fbx", "model_urls.glb", "texture_urls.0.base_color"]), err)
        rc, out, err = self.cli(["fetch", "--endpoint", "rigging", "--task-id", "task-1", "--plan", "pro", "--asset", "hero",
                                 "--root", str(self.root), "--outputs", "*rigged_character_glb*"], FakeMeshy(output=rig))
        self.assertEqual(rc, 0, err)
        (e,) = json.loads((self.root / "art/meshy/manifest.json").read_text())["assets"]
        self.assertEqual((e["output"], e["prompt"]), ("result.rigged_character_glb_url", "a kopis, as sent"))

    def test_undetermined_licence_is_refused_before_any_download_or_credit(self):
        for plan in (None, "", "trial", "unknown"):
            with self.assertRaises(mz.Refused):
                mz.licence_for(plan)
        fake = FakeMeshy()
        args = ["fetch", "--endpoint", "text-to-3d", "--task-id", "task-1", "--asset", "kopis", "--root", str(self.root)]
        rc, _, err = self.cli(args, fake)
        self.assertEqual(rc, 1)
        self.assertIn("licence undetermined", err)
        self.assertFalse(any("assets.meshy.ai" in u for _, u, _ in fake.seen))
        self.assertFalse((self.root / "art").exists())
        fake = FakeMeshy()
        rc, _, _ = self.cli(["run", "--endpoint", "text-to-3d", "--params", str(self.params), "--asset", "k",
                             "--plan", "trial", "--root", str(self.root)], fake)
        self.assertEqual((rc, fake.seen), (1, []))          # run refuses before spending credits

    def test_run_writes_sha256_names_and_a_manifest_without_the_key(self):
        fake = FakeMeshy(statuses=("PENDING", "SUCCEEDED"))
        args = ["run", "--endpoint", "text-to-3d", "--params", str(self.params), "--plan", "Pro",
                "--asset", "kopis", "--root", str(self.root)]
        rc, out, err = self.cli(args, fake)
        self.assertEqual(rc, 0, err)
        digest = hashlib.sha256(FakeMeshy.GLB).hexdigest()
        self.assertTrue((self.root / "art/meshy" / f"{digest}.glb").is_file())
        self.assertFalse(list((self.root / "art/meshy").glob("*.fbx")))      # default outputs: glb only
        man = json.loads((self.root / "art/meshy/manifest.json").read_text())
        (e,) = man["assets"]
        self.assertEqual((e["sha256"], e["task_id"], e["endpoint"], e["plan"], e["licence_id"]),
                         (digest, "task-1", "text-to-3d", "pro", "LicenseRef-Meshy-Paid"))
        self.assertEqual((e["prompt"], e["consumed_credits"], e["created"]), ("a bronze kopis, game asset", 15, "2026-10-31"))
        self.assertEqual(e["params"]["target_polycount"], 8000)
        for (m, url, auth) in fake.seen:
            self.assertEqual(auth is not None, url.startswith("https://api.meshy.ai/"), url)   # key to the API only
        written = self.everything_written()
        self.assertNotIn(self.KEY, written + out + err)
        self.assertEqual((self.root / ".cache/meshy/.gitignore").read_text(), "*\n")
        before = (self.root / "art/meshy/manifest.json").read_bytes()
        self.cli(["fetch", "--endpoint", "text-to-3d", "--task-id", "task-1", "--plan", "pro", "--asset", "kopis",
                  "--root", str(self.root)], FakeMeshy())
        self.assertEqual((self.root / "art/meshy/manifest.json").read_bytes(), before)   # same task, same bytes

    def test_free_plan_carries_the_attribution(self):
        rc, _, err = self.cli(["fetch", "--endpoint", "text-to-3d", "--task-id", "task-1", "--plan", "free",
                               "--asset", "k", "--root", str(self.root), "--outputs", "*glb*,*fbx*"], FakeMeshy())
        self.assertEqual(rc, 0, err)
        man = json.loads((self.root / "art/meshy/manifest.json").read_text())
        self.assertEqual({a["licence_id"] for a in man["assets"]}, {"CC-BY-4.0"})
        self.assertTrue(all("Meshy" in a["attribution"] for a in man["assets"]))
        self.assertEqual(len(man["assets"]), 2)
        self.assertEqual(man["assets"][0]["params_source"], "unknown: task not created by meshy.py")

    def test_a_key_echoed_by_the_server_is_masked(self):
        rc, out, err = self.cli(["create", "--endpoint", "text-to-3d", "--params", str(self.params)], FakeMeshy(leak=True))
        self.assertEqual(rc, 1)
        self.assertIn("no task was created", err)
        self.assertIn("***", err)
        self.assertNotIn(self.KEY, out + err)

    def test_local_image_is_sent_inline_and_recorded_by_hash(self):
        png = self.root / "concept.png"
        png.write_bytes(References.PNG)
        self.params.write_text(json.dumps({"image_url": "@concept.png", "texture_model": "meshy-7"}))
        rc, out, err = self.cli(["create", "--endpoint", "image-to-3d", "--params", str(self.params), "--root", str(self.root), "--dry-run"], FakeMeshy())
        self.assertEqual(rc, 0, err)
        body = json.loads(out)["body"]
        self.assertIn(hashlib.sha256(References.PNG).hexdigest(), body["image_url"])
        self.assertNotIn("base64", out)
        png.write_bytes(b"<html>")
        rc, _, _ = self.cli(["create", "--endpoint", "image-to-3d", "--params", str(self.params), "--root", str(self.root), "--dry-run"], FakeMeshy())
        self.assertEqual(rc, 1)

    def test_download_refusals(self):
        dest = self.root / "d"
        with self.assertRaises(mz.Refused):
            mz.download("http://assets.meshy.ai/x.glb", "model_urls.glb", dest, opener=FakeMeshy())
        with self.assertRaises(mz.Refused):
            mz.download("https://assets.meshy.ai/x", "model_urls.glb", dest,
                        opener=lambda r, t: FakeResp(200, b"<html>", url=r.full_url))
        with self.assertRaises(mz.Refused):
            mz.download("https://assets.meshy.ai/x", "model_urls.glb", dest,
                        opener=lambda r, t: FakeResp(403, b"", url=r.full_url))
        with self.assertRaises(mz.Refused):
            mz.download("https://assets.meshy.ai/x.glb", "model_urls.glb", dest, opener=FakeMeshy(), limit=10)
        self.assertEqual([p.name for p in dest.iterdir()], [])     # no temp file left behind

    def test_a_redirect_off_the_api_drops_the_key(self):
        import urllib.request
        h = mz.HttpsOnly()
        req = urllib.request.Request("https://api.meshy.ai/openapi/v2/text-to-3d/t",
                                     headers={"Authorization": f"Bearer {self.KEY}"})
        new = h.redirect_request(req, None, 302, "Found", {}, "https://assets.meshy.ai/t/model.glb")
        self.assertIsNone(new.get_header("Authorization"))
        same = h.redirect_request(req, None, 302, "Found", {}, "https://api.meshy.ai/openapi/v2/text-to-3d/u")
        self.assertIsNotNone(same.get_header("Authorization"))
        with self.assertRaises(mz.Refused):
            h.redirect_request(req, None, 302, "Found", {}, "http://api.meshy.ai/x")

    def test_inspect_a_synthetic_glb(self):
        g = {"asset": {"version": "2.0", "generator": "synthetic"}, "scene": 0, "scenes": [{"nodes": [0, 2]}],
             "nodes": [{"name": "Root", "translation": [0, 0, 1], "children": [1]},
                       {"name": "Blade", "mesh": 0, "rotation": [0, 0, 0.7071068, 0.7071068]},
                       {"name": "Hips"}],
             "meshes": [{"name": "blade", "primitives": [{"attributes": {"POSITION": 0}, "indices": 1}]}],
             "accessors": [{"count": 4, "min": [0, -0.1, -0.02], "max": [0.9, 0.1, 0.02]}, {"count": 6},
                           {"count": 2, "max": [1.25]}],
             "skins": [{"name": "Armature", "joints": [2], "skeleton": 2}],
             "animations": [{"name": "Swing", "samplers": [{"input": 2, "output": 0}], "channels": [{}]}],
             "materials": [{"name": "steel", "pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}, "normalTexture": {"index": 1}}],
             "extensionsUsed": ["KHR_draco_mesh_compression"]}
        js = json.dumps(g).encode()
        js += b" " * (-len(js) % 4)
        path = self.root / "x.glb"
        path.write_bytes(b"glTF" + struct.pack("<II", 2, 20 + len(js)) + struct.pack("<I4s", len(js), b"JSON") + js)
        r = mz.inspect(path)
        self.assertEqual(r["triangles"], 2)
        self.assertEqual(r["bounds"]["height_axis"], "y")              # the blade, rotated 90 degrees about Z, stands up
        self.assertAlmostEqual(r["bounds"]["size"][1], 0.9, 5)
        self.assertAlmostEqual(r["bounds"]["min"][2], 0.98, 5)         # parent translation applied
        self.assertEqual(r["skins"][0]["joint_names"], ["Hips"])
        self.assertEqual(r["animations"], [{"name": "Swing", "duration": 1.25, "channels": 1}])
        self.assertEqual(r["materials"][0]["maps"], ["baseColorTexture", "normalTexture"])
        self.assertEqual(r["extensions_used"], ["KHR_draco_mesh_compression"])
        (self.root / "bad.glb").write_bytes(b"PK\x03\x04")
        with self.assertRaises(mz.Refused):
            mz.inspect(self.root / "bad.glb")


if __name__ == "__main__":
    unittest.main(verbosity=1)
