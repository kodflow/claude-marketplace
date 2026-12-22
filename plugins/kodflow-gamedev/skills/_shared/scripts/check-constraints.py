#!/usr/bin/env python3
"""Judge a move's constraints against sampled pose tracks.

    python3 -I check-constraints.py --constraints <move>.constraints.json \
        --track run.pose.json [--track …] [--view 3d|iso|profile] \
        [--all-hard] [--status confirmed] [--allow-unevaluated] \
        [--baseline <run>.json] [--json]
    python3 -I check-constraints.py --constraints <move>.constraints.json --coverage \
        [--root <project>] [--sources <dir>]…

--coverage holds the coverage rule, here and nowhere else: every defect of
../reference-defects.json is either marked not applicable (when its
`required_when` allows it, and the reason does not defer to another move)
or covered by at least one hard constraint of this file whose `source` is
the sha256 of a verified source — a cache entry whose match is exact or
normalised, in <project>/docs/anim/sources/, this plugin's
skills/_shared/sources/, or a --sources directory —, whose nature is one the
defect admits (its `natures`), and which is evaluable on the project: every
name it uses is in the rig map (the constraints' `rig_map`, under --root),
every marker it uses is declared for its clip there (`clips.<clip>.markers`),
and its clip is one docs/anim/sampling.json samples for the move, when that
file lists the move. A spec that fails it is refused. With tracks as well,
the coverage verdict joins the run's.

Inputs are move-constraints/v1 (what the panel wrote) and pose-track/v1 (what
a sampler measured: world transforms of bones and props, world points of
landmarks, per frame). Nothing here knows an engine: the samplers have
already mapped the engine's names to the rig map's logical names.

A constraint the tracks cannot measure (a clip not sampled, a name missing, an
empty window) is unevaluated, never passed. The run fails when a hard
constraint fails, when nothing applies (total 0), or when fewer were evaluated
than apply, unless --allow-unevaluated: a checker that passes what it could
not read is the failure this exists to prevent.

--baseline names the record of an earlier review of the same clip
(docs/anim/runs/, written by feedback-rules.py record-run --report). Each
result then carries `previous` and `delta`, and the report lists what fails or
passes since. It informs; the verdict stays that of this run alone. A
constraint whose definition changed is not compared.

Standard library only, Python 3.9 or later. Coordinates are right-handed,
+Y up; angles are degrees, lengths metres, time seconds.
"""
import argparse
import os
import re
import hashlib
import json
import math
import sys

EXIT_OK, EXIT_FAIL, EXIT_USAGE = 0, 1, 2
KINDS = ("joint_angle", "frame_pose", "vector_angle", "velocity", "trajectory",
         "phase_offset", "reach_ratio", "grip", "handedness")


class Unmeasurable(Exception):
    """The tracks do not hold what the constraint needs."""


# ---------------------------------------------------------------- vectors

def sub(a, b):
    return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]


def add(a, b):
    return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]


def scale(a, k):
    return [a[0] * k, a[1] * k, a[2] * k]


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def norm(a):
    return math.sqrt(dot(a, a))


def unit(a):
    n = norm(a)
    if n < 1e-12:
        raise Unmeasurable("zero-length vector")
    return scale(a, 1.0 / n)


def angle(a, b):
    c = dot(unit(a), unit(b))
    return math.degrees(math.acos(max(-1.0, min(1.0, c))))


# ------------------------------------------------------------ quaternions
# [x, y, z, w], as three.js and Godot store them.

def qnorm(q):
    n = math.sqrt(sum(c * c for c in q))
    if n < 1e-12:
        raise Unmeasurable("zero quaternion")
    return [c / n for c in q]


def qconj(q):
    return [-q[0], -q[1], -q[2], q[3]]


def qmul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return [aw * bx + ax * bw + ay * bz - az * by,
            aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw,
            aw * bw - ax * bx - ay * by - az * bz]


def qrot(q, v):
    p = qmul(qmul(q, [v[0], v[1], v[2], 0.0]), qconj(q))
    return p[:3]


def qangle(q):
    q = qnorm(q)
    return math.degrees(2.0 * math.acos(min(1.0, abs(q[3]))))


def swing_twist(q, axis):
    """Split q into swing·twist around the unit axis; return (swing°, signed twist°)."""
    q = qnorm(q)
    a = unit(axis)
    p = dot(q[:3], a)
    tw = [a[0] * p, a[1] * p, a[2] * p, q[3]]
    if norm(tw[:3]) < 1e-12 and abs(tw[3]) < 1e-12:
        twist = 180.0
        tw = [a[0], a[1], a[2], 0.0]
    else:
        tw = qnorm(tw)
        twist = math.degrees(2.0 * math.atan2(dot(tw[:3], a), tw[3]))
    twist = (twist + 180.0) % 360.0 - 180.0
    swing = qmul(q, qconj(tw))
    return qangle(swing), twist


def qmat(q):
    x, y, z, w = qnorm(q)
    return [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]


def euler(q, order):
    """Intrinsic Euler angles in degrees, three.js's convention (Euler.setFromRotationMatrix)."""
    m = qmat(q)
    m11, m12, m13 = m[0]
    m21, m22, m23 = m[1]
    m31, m32, m33 = m[2]
    c = lambda v: max(-1.0, min(1.0, v))
    if order == "XYZ":
        y = math.asin(c(m13))
        x, z = (math.atan2(-m23, m33), math.atan2(-m12, m11)) if abs(m13) < 0.9999999 else (math.atan2(m32, m22), 0.0)
    elif order == "YXZ":
        x = math.asin(-c(m23))
        y, z = (math.atan2(m13, m33), math.atan2(m21, m22)) if abs(m23) < 0.9999999 else (math.atan2(-m31, m11), 0.0)
    elif order == "ZXY":
        x = math.asin(c(m32))
        y, z = (math.atan2(-m31, m33), math.atan2(-m12, m22)) if abs(m32) < 0.9999999 else (0.0, math.atan2(m21, m11))
    elif order == "ZYX":
        y = math.asin(-c(m31))
        x, z = (math.atan2(m32, m33), math.atan2(m21, m11)) if abs(m31) < 0.9999999 else (0.0, math.atan2(-m12, m22))
    elif order == "YZX":
        z = math.asin(c(m21))
        x, y = (math.atan2(-m23, m22), math.atan2(-m31, m11)) if abs(m21) < 0.9999999 else (0.0, math.atan2(m13, m33))
    elif order == "XZY":
        z = math.asin(-c(m12))
        x, y = (math.atan2(m32, m22), math.atan2(m13, m11)) if abs(m12) < 0.9999999 else (math.atan2(-m23, m33), 0.0)
    else:
        raise Unmeasurable(f"unknown Euler order {order!r}")
    return {"x": math.degrees(x), "y": math.degrees(y), "z": math.degrees(z)}


# ------------------------------------------------------------------ track

class Track:
    """One pose-track/v1 clip."""

    def __init__(self, doc, path):
        if doc.get("schema_version") != "pose-track/v1":
            raise ValueError(f"{path}: schema_version is not pose-track/v1")
        self.path = path
        self.clip = doc["clip"]
        self.fps = float(doc["fps"])
        self.frames = doc["frames"]
        if not self.frames:
            raise ValueError(f"{path}: no frames")
        self.duration = float(doc.get("duration") or (self.frames[-1]["t"] - self.frames[0]["t"]) or 1.0)
        self.markers = doc.get("markers") or {}
        self.rest = doc.get("rest") or {}
        self.t0 = float(self.frames[0]["t"])

    def share(self, f):
        return (float(f["t"]) - self.t0) / self.duration if self.duration else 0.0

    def resolve(self, w):
        if isinstance(w, str):
            if w not in self.markers:
                raise Unmeasurable(f"marker {w!r} not in clip {self.clip}")
            return float(self.markers[w])
        return float(w)

    def window(self, c):
        w = c.get("window") or {}
        lo = self.resolve(w.get("from", 0.0))
        hi = self.resolve(w.get("to", 1.0))
        eps = 0.5 / (self.fps * self.duration) if self.duration else 1e-9
        idx = [i for i, f in enumerate(self.frames) if lo - eps <= self.share(f) <= hi + eps]
        if not idx:
            raise Unmeasurable(f"empty window {lo:.3f}–{hi:.3f} in clip {self.clip}")
        return idx

    def frame_at(self, share):
        best = min(range(len(self.frames)), key=lambda i: abs(self.share(self.frames[i]) - share))
        return best

    @staticmethod
    def _node(f, name):
        for key in ("bones", "props"):
            n = (f.get(key) or {}).get(name)
            if n is not None:
                return n
        return None

    def point(self, i, name):
        f = self.frames[i]
        p = (f.get("landmarks") or {}).get(name)
        if p is not None:
            return [float(v) for v in p]
        n = self._node(f, name)
        if n is None:
            raise Unmeasurable(f"{name!r} absent from clip {self.clip}")
        return [float(v) for v in n["p"]]

    def quat(self, i, name):
        n = self._node(self.frames[i], name)
        if n is None or "q" not in n:
            raise Unmeasurable(f"no orientation for {name!r} in clip {self.clip}")
        return qnorm([float(v) for v in n["q"]])

    def rest_quat(self, name):
        n = (self.rest.get("bones") or {}).get(name) or (self.rest.get("props") or {}).get(name)
        return qnorm([float(v) for v in n["q"]]) if n and "q" in n else None

    def rest_point(self, name):
        n = (self.rest.get("bones") or {}).get(name) or (self.rest.get("props") or {}).get(name)
        if n and "p" in n:
            return [float(v) for v in n["p"]]
        lm = (self.rest.get("landmarks") or {}).get(name)
        return [float(v) for v in lm] if lm else None

    def vector(self, i, spec):
        if "world" in spec:
            return [float(v) for v in spec["world"]]
        if "from" in spec:
            return sub(self.point(i, spec["to"]), self.point(i, spec["from"]))
        if "axis" in spec:
            return qrot(self.quat(i, spec["of"]), [float(v) for v in spec["axis"]])
        raise Unmeasurable(f"vector spec {spec!r} names no direction")

    def local(self, i, name, ref):
        """name's point in ref's frame."""
        return qrot(qconj(self.quat(i, ref)), sub(self.point(i, name), self.point(i, ref)))


# --------------------------------------------------------------- measures
# Each returns a list of (frame index, value); a few return one value at
# index -1 (a statistic of the whole window).

def m_joint_angle(tr, c, idx):
    bone, parent = c["bone"], c["parent"]
    rest_rel = None
    rb, rp = tr.rest_quat(bone), tr.rest_quat(parent)
    if rb is not None and rp is not None:
        rest_rel = qmul(qconj(rp), rb)
    out = []
    for i in idx:
        rel = qmul(qconj(tr.quat(i, parent)), tr.quat(i, bone))
        if rest_rel is not None:
            rel = qmul(qconj(rest_rel), rel)
        comp = c["component"]
        if comp == "total":
            v = qangle(rel)
        elif comp in ("swing", "twist"):
            if "axis" not in c:
                raise Unmeasurable("swing/twist needs a local axis")
            s, t = swing_twist(rel, c["axis"])
            v = s if comp == "swing" else t
        else:
            v = euler(rel, c.get("order", "XYZ"))[c.get("euler_axis", "x")]
        out.append((i, v))
    return out


def m_frame_pose(tr, c, idx):
    out = []
    for i in idx:
        if "orientation" in c:
            o = c["orientation"]
            a = qrot(tr.quat(i, c["target"]), o["axis"])
            b = qrot(tr.quat(i, c["ref"]), o["ref_axis"])
            out.append((i, angle(a, b)))
            continue
        p = tr.local(i, c["target"], c["ref"])
        comp = c.get("component", "distance")
        out.append((i, norm(p) if comp == "distance" else p["xyz".index(comp)]))
    return out


def m_vector_angle(tr, c, idx):
    return [(i, angle(tr.vector(i, c["a"]), tr.vector(i, c["b"]))) for i in idx]


def _positions(tr, name, ref, idx):
    return [tr.local(i, name, ref) if ref else tr.point(i, name) for i in idx]


def m_velocity(tr, c, idx):
    if len(idx) < 2:
        raise Unmeasurable("velocity needs two frames")
    out = []
    ref = c.get("relative_to")
    if c.get("mode", "linear") == "angular":
        bone = c.get("bone") or c.get("point")
        for a, b in zip(idx, idx[1:]):
            dt = float(tr.frames[b]["t"]) - float(tr.frames[a]["t"])
            qa, qb = tr.quat(a, bone), tr.quat(b, bone)
            if ref:
                qa, qb = qmul(qconj(tr.quat(a, ref)), qa), qmul(qconj(tr.quat(b, ref)), qb)
            out.append((b, qangle(qmul(qb, qconj(qa))) / dt if dt > 0 else 0.0))
        return out
    pts = _positions(tr, c["point"], ref, idx)
    for k in range(1, len(idx)):
        dt = float(tr.frames[idx[k]]["t"]) - float(tr.frames[idx[k - 1]]["t"])
        out.append((idx[k], norm(sub(pts[k], pts[k - 1])) / dt if dt > 0 else 0.0))
    return out


def m_trajectory(tr, c, idx):
    if len(idx) < 3:
        raise Unmeasurable("a trajectory needs three frames")
    ref = c.get("relative_to")
    pts = _positions(tr, c["point"], ref, idx)
    metric = c["metric"]
    if metric == "velocity_axis_angle":
        if "blade_axis" not in c:
            raise Unmeasurable("velocity_axis_angle needs blade_axis")
        out = []
        for k in range(1, len(idx)):
            v = sub(pts[k], pts[k - 1])
            if norm(v) < 1e-9:
                continue
            ax = tr.vector(idx[k], c["blade_axis"])
            if ref:
                ax = qrot(qconj(tr.quat(idx[k], ref)), ax)
            a = angle(v, ax)
            out.append((idx[k], min(a, 180.0 - a)))
        if not out:
            raise Unmeasurable("the point does not move in the window")
        return out
    path = sum(norm(sub(pts[k], pts[k - 1])) for k in range(1, len(pts)))
    if metric == "path_length":
        return [(-1, path)]
    if path < 1e-9:
        raise Unmeasurable("the point does not move in the window")
    chord = sub(pts[-1], pts[0])
    if metric == "chord_arc_ratio":
        return [(-1, norm(chord) / path)]
    if metric == "displacement_angle":
        if "against" not in c:
            raise Unmeasurable("displacement_angle needs against")
        ag = tr.vector(idx[0], c["against"])
        if ref:
            ag = qrot(qconj(tr.quat(idx[0], ref)), ag)
        return [(-1, angle(chord, ag))]
    raise Unmeasurable(f"unknown trajectory metric {metric!r}")


def _series(tr, s, idx):
    comp = "xyz".index(s["component"])
    return [(tr.local(i, s["point"], s["ref"]) if s.get("ref") else tr.point(i, s["point"]))[comp] for i in idx]


def m_phase_offset(tr, c, idx):
    """Cyclic lag of b behind a, as a share of the window, by cross-correlation."""
    a, b = _series(tr, c["a"], idx), _series(tr, c["b"], idx)
    n = len(a)
    if n < 4:
        raise Unmeasurable("phase needs four frames")
    ma, mb = sum(a) / n, sum(b) / n
    a = [x - ma for x in a]
    b = [x - mb for x in b]
    if max(map(abs, a)) < 1e-9 or max(map(abs, b)) < 1e-9:
        raise Unmeasurable("a series does not move: no phase")
    best, lag = None, 0
    for k in range(n):
        r = sum(a[j] * b[(j + k) % n] for j in range(n))
        if best is None or r > best:
            best, lag = r, k
    return [(-1, lag / n)]


def m_reach_ratio(tr, c, idx):
    chain = c["chain"]
    rest = [tr.rest_point(n) for n in chain]
    if all(p is not None for p in rest):
        full = sum(norm(sub(rest[k], rest[k - 1])) for k in range(1, len(rest)))
    else:
        i0 = idx[0]
        full = sum(norm(sub(tr.point(i0, chain[k]), tr.point(i0, chain[k - 1]))) for k in range(1, len(chain)))
    if full < 1e-9:
        raise Unmeasurable("the chain has no length")
    return [(i, norm(sub(tr.point(i, c["to"]), tr.point(i, c["from"]))) / full) for i in idx]


def _closest_on_line(p, a, d):
    d = unit(d)
    return add(a, scale(d, dot(sub(p, a), d)))


def m_grip(tr, c, idx):
    out = []
    for i in idx:
        palm = tr.point(i, c["palm"])
        g = c["grip_axis"]
        if "from" not in g:
            raise Unmeasurable("grip_axis must run from a point to a point (pommel side to blade side)")
        a = tr.point(i, g["from"])
        d = sub(tr.point(i, g["to"]), a)
        on = _closest_on_line(palm, a, d)
        check = c["check"]
        if check == "palm_distance":
            out.append((i, norm(sub(palm, on))))
        elif check == "fingers_wrap":
            fingers = c.get("fingers") or []
            if not fingers:
                raise Unmeasurable("fingers_wrap needs finger landmarks")
            to_palm = sub(palm, on)
            if norm(to_palm) < 1e-6:
                raise Unmeasurable("the palm sits on the grip axis: no side to compare")
            far = 0
            for fn in fingers:
                fp = tr.point(i, fn)
                if dot(sub(fp, _closest_on_line(fp, a, d)), to_palm) < 0:
                    far += 1
            out.append((i, far / len(fingers)))
        elif check == "index_toward_blade":
            v = sub(tr.point(i, c["index"]), tr.point(i, c["pinky"]))
            out.append((i, 1.0 if dot(v, d) > 0 else -1.0))
        else:
            raise Unmeasurable(f"unknown grip check {check!r}")
    return out


def m_handedness(tr, c, idx):
    """sign det[(index−pinky), (middle−wrist), (palm−center)]: +1 right hand, −1 left."""
    out = []
    for i in idx:
        u = sub(tr.point(i, c["index"]), tr.point(i, c["pinky"]))
        v = sub(tr.point(i, c["middle"]), tr.point(i, c["wrist"]))
        n = sub(tr.point(i, c["palm"]), tr.point(i, c["center"]))
        d = dot(u, cross(v, n))
        out.append((i, 1.0 if d > 0 else -1.0))
    return out


MEASURES = {"joint_angle": m_joint_angle, "frame_pose": m_frame_pose, "vector_angle": m_vector_angle,
            "velocity": m_velocity, "trajectory": m_trajectory, "phase_offset": m_phase_offset,
            "reach_ratio": m_reach_ratio, "grip": m_grip, "handedness": m_handedness}


# ------------------------------------------------------------------ tests

def inside(v, t):
    return ("min" not in t or v >= t["min"]) and ("max" not in t or v <= t["max"])


def judge(tr, series, t):
    """(value reported, passed) for a series under the constraint's test."""
    stat = t["stat"]
    vals = [v for _, v in series]
    if not vals:
        raise Unmeasurable("nothing measured")
    if len(series) == 1 and series[0][0] == -1:
        return vals[0], inside(vals[0], t)
    if stat == "all":
        worst = [v for v in vals if not inside(v, t)]
        return (worst[0] if worst else (min(vals) if "min" in t else max(vals))), not worst
    if stat == "any":
        good = [v for v in vals if inside(v, t)]
        return (good[0] if good else vals[0]), bool(good)
    if stat == "mean":
        v = sum(vals) / len(vals)
    elif stat == "max":
        v = max(vals)
    elif stat == "min":
        v = min(vals)
    elif stat == "peak_to_peak":
        v = max(vals) - min(vals)
    elif stat == "at":
        want = tr.frame_at(tr.resolve(t["at"]))
        hit = [v for i, v in series if i == want]
        if not hit:
            raise Unmeasurable(f"frame at {t['at']} is outside the window")
        v = hit[0]
    else:
        raise Unmeasurable(f"unknown stat {stat!r}")
    return v, inside(v, t)


# --------------------------------------------------------------- coverage

SHARED = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHA = re.compile(r"^[0-9a-f]{64}$")
HEADER = re.compile(r"```json[ \t]*\n(.*?)\n```", re.S)


def verified_source(sha, dirs):
    """The cache entry of a verified source with this sha256, or None."""
    for d in dirs:
        path = os.path.join(d, f"{sha}.md")
        try:
            with open(path, encoding="utf-8") as f:
                m = HEADER.search(f.read())
            rec = json.loads(m.group(1)) if m else {}
        except (OSError, ValueError):
            continue
        if rec.get("sha256") == sha and rec.get("match_mode") in ("exact", "normalised"):
            return path
    return None


# Fields whose values name bones, props or landmarks, at any depth of a
# constraint except its window, test and observable (those name markers or views).
NAME_KEYS = ("bone", "parent", "target", "ref", "point", "relative_to", "palm", "index", "pinky",
             "middle", "wrist", "center", "from", "to", "of", "chain", "fingers")
NOT_NAMES = ("window", "test", "observable")


def names_used(c, top=True):
    out = []
    for k, v in c.items():
        if top and k in NOT_NAMES:
            continue
        if isinstance(v, dict):
            out += names_used(v, top=False)
        elif k in NAME_KEYS and isinstance(v, str):
            out.append(v)
        elif k in NAME_KEYS and isinstance(v, list):
            out += [x for x in v if isinstance(x, str)]
    return out


def markers_used(c):
    w = c.get("window") or {}
    out = [w[k] for k in ("from", "to") if isinstance(w.get(k), str)]
    at = (c.get("test") or {}).get("at")
    return out + ([at] if isinstance(at, str) else [])


def load_project(root, doc):
    """What the project declares: the rig map's names and clip markers, and the move's sampled clips."""
    rel = str(doc.get("rig_map") or "docs/anim/rig-map.json")
    path = rel if os.path.isabs(rel) else os.path.join(root, rel)
    try:
        rig = load_json(path)
    except (OSError, ValueError) as e:
        return {"error": f"rig map {rel} unreadable ({e})"}
    names = set()
    for k in ("bones", "props", "landmarks"):
        names |= set((rig.get(k) or {}).keys())
    markers = {}
    for clip, spec in (rig.get("clips") or {}).items():
        m = (spec or {}).get("markers") or []
        markers[clip] = set(m.keys() if isinstance(m, dict) else m)
    clips = None
    try:
        move = (load_json(os.path.join(root, "docs", "anim", "sampling.json")).get("moves") or {}).get(doc.get("move"))
        if isinstance(move, dict) and move.get("clips"):
            clips = set(move["clips"])
    except (OSError, ValueError):
        pass
    return {"rig_map": rel, "names": names, "markers": markers, "clips": clips}


def unevaluable(c, doc, project):
    """Why the constraint cannot be measured on this project, or None."""
    if project.get("error"):
        return f"{project['error']}: evaluability cannot be shown"
    clip = c.get("clip", doc.get("clip"))
    if project["clips"] is not None and clip not in project["clips"]:
        return (f"runs on clip {clip!r}, which sampling.json does not sample for {doc.get('move')!r}: "
                f"sample it, or report the gap in rig_map_gaps")
    for n in names_used(c):
        if n not in project["names"]:
            return (f"names {n!r}, which {project['rig_map']} does not define: "
                    f"add it to the rig map, or report it in rig_map_gaps ({{\"name\": \"{n}\", \"needed_for\": \"{c.get('id')}\"}})")
    declared = project["markers"].get(clip, set())
    for m in markers_used(c):
        if m not in declared:
            return (f"needs marker {m!r}, which clip {clip!r} does not declare ({project['rig_map']} clips.{clip}.markers): "
                    f"declare it if the clip has it, or report it in rig_map_gaps ({{\"name\": \"{m}\", \"needed_for\": \"{c.get('id')}\"}})")
    return None


def field(c, dotted):
    v = c
    for part in dotted.split("."):
        v = v.get(part) if isinstance(v, dict) else None
    return v


def nature_of(c, natures):
    """The first nature of the defect the constraint has, or None."""
    for n in natures:
        if c.get("kind") != n["kind"]:
            continue
        if any(field(c, k) in (None, "", []) for k in n.get("present", [])):
            continue
        if any(field(c, k) not in allowed for k, allowed in n.get("match", {}).items()):
            continue
        if any(not re.search(rx, str(field(c, k) or "")) for k, rx in n.get("pattern", {}).items()):
            continue
        return n
    return None


def coverage(doc, dirs, project, catalogue_path=None):
    """Faults of the coverage rule; an empty list means the spec may ship.

    project is load_project()'s answer: what the project declares, against
    which each covering constraint must be evaluable.
    """
    catalogue_path = catalogue_path or os.path.join(SHARED, "reference-defects.json")
    try:
        cat = load_json(catalogue_path)
        defects = cat["defects"]
        deferral = re.compile(cat["deferral"])
    except (OSError, ValueError, KeyError, re.error) as e:
        return [f"reference defects unreadable ({e}): nothing can be judged"]
    cov = doc.get("coverage")
    if not isinstance(cov, dict):
        return ["no coverage map: every reference defect must be covered or marked not_applicable"]
    by_id = {c.get("id"): c for c in doc.get("constraints") or []}
    weapon = str(doc.get("weapon") or "").strip().lower()
    faults = []
    for d in defects:
        did = d["id"]
        entry = cov.get(did)
        if not isinstance(entry, dict):
            faults.append(f"{did}: neither covered nor marked not_applicable")
            continue
        if "not_applicable" in entry:
            why = str(entry["not_applicable"]).strip()
            if d.get("required_when", {}).get("weapon") == "any" and weapon not in ("", "none"):
                faults.append(f"{did}: required for an armed move (weapon {weapon}), cannot be not_applicable")
            elif not why:
                faults.append(f"{did}: not_applicable without a reason")
            elif deferral.search(why):
                faults.append(f"{did}: not_applicable defers to another move ({why!r}); "
                              f"a defect that applies to this move is covered in this move's own constraints")
            continue
        ids = entry.get("constraints") or []
        good = []
        for cid in ids:
            c = by_id.get(cid)
            if c is None:
                faults.append(f"{did}: {cid} is not a constraint of this file")
            elif c.get("severity") != "hard":
                faults.append(f"{did}: {cid} is soft; only a hard constraint covers a defect")
            elif not SHA.match(str(c.get("source", ""))):
                faults.append(f"{did}: {cid} has no source sha256")
            elif not verified_source(c["source"], dirs):
                faults.append(f"{did}: {cid} cites {c['source'][:12]}…, which is not a verified source")
            elif not nature_of(c, d["natures"]):
                faults.append(f"{did}: {cid} ({c.get('kind')}) does not measure this defect; it admits "
                              + "; ".join(n["label"] for n in d["natures"]))
            else:
                why = unevaluable(c, doc, project)
                if why:
                    faults.append(f"{did}: {cid} is not evaluable on this project: it {why}")
                else:
                    good.append(cid)
        if not good:
            faults.append(f"{did}: no hard, sourced, evaluable constraint of a nature this defect admits covers it")
    return faults


# ------------------------------------------------------------------- main

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def load_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


NOT_MEASURED = ("rationale", "source", "status", "severity", "proposed_by", "observable")


def definition_of(c, default_clip):
    """A hash of what a constraint measures, its prose and its standing left out."""
    d = {k: v for k, v in c.items() if k not in NOT_MEASURED}
    d.setdefault("clip", default_clip)
    return hashlib.sha256(json.dumps(d, sort_keys=True).encode()).hexdigest()[:16]


def load_baseline(path):
    """An earlier review, as `feedback-rules.py record-run --report` recorded it."""
    run = load_json(path)
    if not isinstance(run, dict):
        raise ValueError(f"{path}: not a JSON object")
    for k, kind in (("values", dict), ("definitions", dict), ("hard_failed", list), ("soft_failed", list)):
        if not isinstance(run.get(k), kind):
            raise ValueError(f"{path}: no {k}, not the record of a review")
    return run


def compare(results, run):
    """Add previous and delta to each result, and return (newly failed, newly
    passed, not compared). A constraint is compared only with itself: another
    definition under the same id is another measure."""
    was_failed = set(run["hard_failed"]) | set(run["soft_failed"])
    newly_failed, newly_passed, not_compared = [], [], []
    for r in results:
        old = run["values"].get(r["id"])
        if old is None or run["definitions"].get(r["id"]) != r["definition"]:
            r.update(previous=None, delta=None)
            not_compared.append(r["id"])
            continue
        r.update(previous=old, delta=round(r["value"] - old, 4) if r["evaluated"] else None)
        if r["evaluated"] and r["passed"] == (r["id"] in was_failed):
            (newly_passed if r["passed"] else newly_failed).append(r["id"])
    return newly_failed, newly_passed, not_compared


def structural(doc):
    """Faults of a constraints document that make it unreadable as a whole."""
    bad = []
    if doc.get("schema_version") != "move-constraints/v1":
        bad.append("schema_version is not move-constraints/v1")
    for k in ("move", "fps", "rig_map", "clip", "constraints"):
        if k not in doc:
            bad.append(f"missing {k}")
    ids = set()
    for c in doc.get("constraints") or []:
        cid = c.get("id", "?")
        if cid in ids:
            bad.append(f"duplicate constraint id {cid}")
        ids.add(cid)
        for k in ("id", "kind", "severity", "status", "observable", "rationale", "test"):
            if k not in c:
                bad.append(f"{cid}: missing {k}")
        if c.get("kind") not in KINDS:
            bad.append(f"{cid}: unknown kind {c.get('kind')!r}")
        if c.get("severity") not in ("hard", "soft"):
            bad.append(f"{cid}: severity must be hard or soft")
        if c.get("status") not in ("proposed", "confirmed"):
            bad.append(f"{cid}: status must be proposed or confirmed")
        if not isinstance(c.get("clip", ""), str):
            bad.append(f"{cid}: clip is not a name")
        if not isinstance(c.get("observable", {}), dict):
            bad.append(f"{cid}: observable is not an object")
        t = c.get("test") or {}
        if not isinstance(t, dict):
            bad.append(f"{cid}: test is not an object")
            continue
        if "min" not in t and "max" not in t:
            bad.append(f"{cid}: test has neither min nor max")
        for k in ("min", "max"):
            if k in t and not isinstance(t[k], (int, float)):
                bad.append(f"{cid}: test {k} is not a number")
    return bad


def evaluate(doc, tracks, view="3d", all_hard=False, status=None):
    results = []
    default_clip = doc["clip"]
    for c in doc["constraints"]:
        if status and c.get("status") != status:
            continue
        if not (c.get("observable") or {}).get(view, view == "3d"):
            continue
        sev = "hard" if all_hard else c["severity"]
        r = {"id": c["id"], "kind": c["kind"], "severity": sev, "status": c["status"],
             "clip": c.get("clip", default_clip), "test": c["test"], "unit": c.get("unit"),
             "definition": definition_of(c, default_clip)}
        tr = tracks.get(r["clip"])
        try:
            if tr is None:
                raise Unmeasurable(f"no track for clip {r['clip']!r}")
            series = MEASURES[c["kind"]](tr, c, tr.window(c))
            value, ok = judge(tr, series, c["test"])
            r.update(evaluated=True, value=round(value, 4), passed=ok)
        except Unmeasurable as e:
            r.update(evaluated=False, passed=None, reason=str(e))
        except (KeyError, TypeError, ValueError, IndexError) as e:
            r.update(evaluated=False, passed=None, reason=f"{type(e).__name__}: {e}")
        results.append(r)
    return results


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--constraints", required=True)
    ap.add_argument("--track", action="append", default=[])
    ap.add_argument("--coverage", action="store_true", help="hold the coverage rule (reference-defects.json)")
    ap.add_argument("--root", default=".", help="project root, for docs/anim/sources/, the rig map and sampling.json (coverage)")
    ap.add_argument("--sources", action="append", default=[], help="another directory of verified sources (coverage)")
    ap.add_argument("--view", default="3d", choices=("3d", "iso", "profile"))
    ap.add_argument("--all-hard", action="store_true", help="treat every constraint as hard (evaluation runs)")
    ap.add_argument("--status", choices=("proposed", "confirmed"), help="only constraints with this status")
    ap.add_argument("--allow-unevaluated", action="store_true")
    ap.add_argument("--baseline", help="run record of an earlier review: adds previous, delta, newly_failed "
                                       "and newly_passed, and never changes the verdict")
    ap.add_argument("--json", action="store_true", help="print the report as JSON")
    a = ap.parse_args(argv)

    if not a.track and not a.coverage:
        ap.error("--track is required unless --coverage is given")
    try:
        doc = load_json(a.constraints)
        tracks = {}
        for p in a.track:
            t = Track(load_json(p), p)
            tracks[t.clip] = t
        baseline = load_baseline(a.baseline) if a.baseline else None
    except (OSError, ValueError, KeyError) as e:
        print(f"check-constraints: cannot read input: {e}", file=sys.stderr)
        return EXIT_USAGE
    bad = structural(doc)
    if bad:
        for b in bad:
            print(f"check-constraints: {a.constraints}: {b}", file=sys.stderr)
        return EXIT_USAGE

    cov_faults = None
    if a.coverage:
        dirs = [os.path.join(a.root, "docs", "anim", "sources"), os.path.join(SHARED, "sources")] + a.sources
        cov_faults = coverage(doc, dirs, load_project(a.root, doc))
    if not a.track:
        if a.json:
            print(json.dumps({"schema": "coverage-report/v1", "move": doc["move"],
                              "constraints_sha256": sha256_file(a.constraints),
                              "verdict": "fail" if cov_faults else "pass", "faults": cov_faults}, indent=2))
        else:
            print(f"{doc['move']}: coverage {'fail' if cov_faults else 'pass'}")
            for f in cov_faults:
                print(f"  -> {f}")
        return EXIT_FAIL if cov_faults else EXIT_OK

    results = evaluate(doc, tracks, a.view, a.all_hard, a.status)
    total = len(results)
    evaluated = sum(1 for r in results if r["evaluated"])
    hard_failed = [r["id"] for r in results if r["evaluated"] and not r["passed"] and r["severity"] == "hard"]
    soft_failed = [r["id"] for r in results if r["evaluated"] and not r["passed"] and r["severity"] == "soft"]
    report = {
        "schema": "constraint-report/v1",
        "move": doc["move"],
        "constraints_sha256": sha256_file(a.constraints),
        "tracks": {t.clip: sha256_file(t.path) for t in tracks.values()},
        "view": a.view, "all_hard": a.all_hard,
        "evaluated": evaluated, "total": total,
        "hard_failed": hard_failed, "soft_failed": soft_failed,
        "results": results,
    }
    if baseline:
        nf, np, nc = compare(results, baseline)
        report["baseline"] = {"file": os.path.basename(a.baseline),
                              "same_constraints": baseline.get("constraints_sha256") == report["constraints_sha256"],
                              "not_compared": nc}
        report["newly_failed"], report["newly_passed"] = nf, np
    reasons = []
    if hard_failed:
        reasons.append(f"{len(hard_failed)} hard constraint(s) failed")
    if total == 0:
        reasons.append("no constraint applies (total 0)")
    if evaluated < total and not a.allow_unevaluated:
        reasons.append(f"only {evaluated}/{total} evaluated")
    if cov_faults:
        reasons.append(f"coverage rule: {len(cov_faults)} fault(s)")
    report["coverage"] = cov_faults
    report["verdict"] = "fail" if reasons else "pass"
    report["why"] = reasons

    if a.json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
    else:
        print(f"{doc['move']}: {report['verdict']} — evaluated {evaluated}/{total}, "
              f"constraints sha256 {report['constraints_sha256'][:12]}")
        for r in results:
            mark = "skip" if not r["evaluated"] else ("ok  " if r["passed"] else "FAIL")
            detail = r.get("reason") if not r["evaluated"] else f"value {r['value']} {r.get('unit') or ''}".rstrip()
            if r["evaluated"] and r.get("previous") is not None:
                detail += f" (was {r['previous']})"
            print(f"  {mark} {r['severity']:4} {r['id']} ({r['kind']}, {r['clip']}): {detail}")
        for k in ("newly_failed", "newly_passed"):
            if report.get(k):
                print(f"  {k.replace('_', ' ')} since {report['baseline']['file']}: {', '.join(report[k])}")
        for w in reasons:
            print(f"  -> {w}")
    return EXIT_FAIL if reasons else EXIT_OK


if __name__ == "__main__":
    sys.exit(main())
