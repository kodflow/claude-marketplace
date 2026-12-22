#!/usr/bin/env python3
"""usage_report.py prices the 5.5 rows exactly and counts dispatches honestly.

A synthetic projects tree stands in for ~/.claude/projects: one main thread, a
handful of subagent transcripts with their `.meta.json`, and a workflow run.
Every dollar figure below is worked out by hand from the published rates, so a
wrong price row, a wrong tier boundary or a double-counted message fails here
and not in a week of real spending.
"""
import json, pathlib, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
REPORT = ROOT / "plugins/kodflow-devops/skills/usage/scripts/usage_report.py"
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f" — {detail}"))
    fails += 0 if ok else 1


def near(a, b):
    return abs(a - b) < 2e-6


def record(msg_id, ts, model=None, usage=None, effort=None, tools=()):
    content = [{"type": "tool_use", "id": t[0], "name": "Agent", "input": t[1]} for t in tools]
    message = {"id": msg_id, "content": content}
    if model:
        message["model"] = model
    if usage is not None:
        message["usage"] = usage
    rec = {"type": "assistant", "timestamp": ts, "message": message}
    if effort:
        rec["effort"] = effort
    return rec


def usage(inp=0, cr=0, w5=0, w1=0, out=0):
    return {"input_tokens": inp, "cache_read_input_tokens": cr, "output_tokens": out,
            "cache_creation_input_tokens": w5 + w1,
            "cache_creation": {"ephemeral_5m_input_tokens": w5, "ephemeral_1h_input_tokens": w1}}


def write(path, records):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(r) + "\n" for r in records), encoding="utf-8")


def meta(path, **fields):
    path.with_suffix(".meta.json").write_text(json.dumps(fields), encoding="utf-8")


M = 1_000_000
base = pathlib.Path(tempfile.mkdtemp())   # a stand-in <config> dir
tmp = base / "projects"
sess = tmp / "proj" / "s1"
sub = sess / "subagents"
T = "2026-11-03T10:{:02d}:00Z"

# One transcript per priced row, each under its own agent type.
rows = {
    "p-opus": ("claude-opus-5-5", usage(M, M, M, M, M)),
    "p-sonnet": ("claude-sonnet-5-5", usage(M, M, M, M, M)),
    "p-haiku-100000": ("claude-haiku-5-5", usage(25_000, 25_000, 25_000, 25_000, 100_000)),
    "p-haiku-100001": ("claude-haiku-5-5", usage(25_001, 25_000, 25_000, 25_000, 100_000)),
    "p-dated": ("claude-haiku-5-5-20260101", usage(25_000, 25_000, 25_000, 25_000, 100_000)),
    "p-1m": ("claude-opus-5-5[1m]", usage(M, 0, 0, 0, 0)),
}
for n, (name, (model, use)) in enumerate(rows.items()):
    f = sub / f"agent-{name}.jsonl"
    write(f, [record(f"m-{name}", T.format(n), model, use, effort="high")])
    meta(f, agentType=name, description=f"priced {name}")
# The same message appended twice is billed once.
dup = sub / "agent-p-dup.jsonl"
write(dup, [record("m-dup", T.format(20), "claude-sonnet-5-5", usage(M), "low")] * 2)
meta(dup, agentType="p-dup")

# Main thread: Agent calls, one repeated id, one fork.
main = tmp / "proj" / "s1.jsonl"
write(main, [
    record("mm-1", T.format(30), "claude-sonnet-5-5", usage(1000), tools=[
        ("tu-a", {"subagent_type": "Plan", "model": "opus", "effort": "high"}),
        ("tu-b", {"subagent_type": "Explore", "model": "haiku"}),
        ("tu-c", {"subagent_type": "general-purpose"}),
        ("tu-f", {"subagent_type": "fork"}),
    ]),
    record("mm-2", T.format(31), "claude-sonnet-5-5", usage(1000), tools=[
        ("tu-a", {"subagent_type": "Plan", "model": "opus", "effort": "high"}),
    ]),
])
b = sub / "agent-disp-b.jsonl"
write(b, [record("m-disp-b", T.format(32), "claude-haiku-5-5", usage(10), "medium")])
meta(b, agentType="Explore", toolUseId="tu-b", effort="medium")

# A 3-wide parallel group (overlapping) and one sequential repeat.
for i in range(3):
    f = sub / f"agent-par{i}.jsonl"
    write(f, [record(f"par{i}a", T.format(40 + i), "claude-sonnet-5-5", usage(10), "low"),
              record(f"par{i}b", T.format(50 + i), "claude-sonnet-5-5", usage(10), "low")])
    meta(f, agentType="par-type", description="same prompt")
for i, (a, z) in enumerate([(0, 5), (30, 35)]):
    f = sub / f"agent-seq{i}.jsonl"
    write(f, [record(f"seq{i}a", f"2026-11-03T11:{a:02d}:00Z", "claude-sonnet-5-5", usage(10), "low"),
              record(f"seq{i}b", f"2026-11-03T11:{z:02d}:00Z", "claude-sonnet-5-5", usage(10), "low")])
    meta(f, agentType="seq-type", description="again")
f = sub / "agent-seq-other.jsonl"
write(f, [record("seqo", "2026-11-03T11:50:00Z", "claude-sonnet-5-5", usage(10), "low")])
meta(f, agentType="seq-type", description="a different one")

# A workflow run with a named agentType, and one detected by its meta alone.
wf = sub / "workflows" / "wf_abc"
for name, agent, phase, model in (("w1", "kodflow-specialists:developer-specialist-go", "Build", "claude-sonnet-5-5"),
                                  ("w2", "workflow-subagent", "Review", "claude-opus-5-5")):
    f = wf / f"agent-{name}.jsonl"
    write(f, [record(f"m-{name}", T.format(45), model, usage(M), "max")])
    meta(f, agentType=agent, workflowPhase=phase, description=f"wf {name}")
lone = sub / "agent-lone.jsonl"
write(lone, [record("m-lone", T.format(46), "claude-sonnet-5-5", usage(M), "max")])
meta(lone, agentType="workflow-subagent", workflowPhase="Solo")

# The tier judge's journal: <config>/kodflow/sessions/<sid>/tier.jsonl, beside projects/.
tier_dir = base / "kodflow" / "sessions" / "s1"
tier_dir.mkdir(parents=True)
(tier_dir / "tier.jsonl").write_text("".join(json.dumps(x) + "\n" for x in (
    {"ts": "2026-11-03T10:30:00Z", "action": "warn", "reason": "tier", "would_refuse": True, "tool_use_id": "tu-c"},
    {"ts": "2026-11-03T10:30:01Z", "action": "pass", "reason": "tier-inert", "would_refuse": False, "tool_use_id": "tu-a"},
    {"ts": "2026-11-10T10:00:00Z", "action": "pass", "reason": "tier-nodef", "would_refuse": False, "tool_use_id": "tu-gone"},
    {"ts": "2026-11-03T10:31:00Z", "action": "pass", "reason": "tier-nodef", "would_refuse": False},
)) + "not json\n")

r = subprocess.run([sys.executable, str(REPORT), "--projects", str(tmp), "--json"],
                   capture_output=True, text=True)
check("the report runs", r.returncode == 0, r.stderr.strip())
out = json.loads(r.stdout)
week = out["weeks"]["2026-W45"]
by_agent = {(x["agent"], x["model"], x["effort"]): x for x in week["by_agent_model"]}


def cost(agent, model):
    return by_agent[(agent, model, "high")]["cost"]["total"]


check("Opus 5.5 row: 4 + 0.20 + 5 + 8 + 20", near(cost("p-opus", "claude-opus-5-5"), 37.2))
check("Sonnet 5.5 row: 2 + 0.10 + 2.50 + 4 + 10", near(cost("p-sonnet", "claude-sonnet-5-5"), 18.6))
check("Haiku at exactly 100 000 prompt tokens stays on the base row",
      near(cost("p-haiku-100000", "claude-haiku-5-5"), 0.060875), str(cost("p-haiku-100000", "claude-haiku-5-5")))
check("Haiku at 100 001 prompt tokens takes the whole request at the long rate",
      near(cost("p-haiku-100001", "claude-haiku-5-5"), 0.3043755))
check("a dated snapshot id prices as its base model",
      near(cost("p-dated", "claude-haiku-5-5"), 0.060875))
check("a [1m] suffix prices as its base model (Opus 5.5 input 4)",
      near(cost("p-1m", "claude-opus-5-5"), 4.0))
check("no 5.5 id falls into unknown_models", out["unknown_models"] == {}, str(out["unknown_models"]))
dup = by_agent[("p-dup", "claude-sonnet-5-5", "low")]
check("a message id appended twice is billed once", dup["requests"] == 1 and near(dup["cost"]["total"], 2.0))
check("the duplicate is counted in stats", out["stats"]["duplicates"] >= 1)

sp = {(x["model"], x["effort"]): x for x in week["subagent_pairs"]}
check("subagent_pairs holds subagent events only (no main-thread sonnet/n-a pair)",
      ("claude-sonnet-5-5", "n/a") not in sp and ("claude-opus-5-5", "high") in sp)

d = out["dispatches"]
check("Agent tool_use ids are deduplicated; forks are apart", d["total"] == 3 and d["forks"] == 1, str(d))
w = d["by_week"]["2026-W45"]
check("model: 2 by call, 0 by definition, 1 unresolved", w["model"] == {"call": 2, "definition": 0, "unresolved": 1}, str(w))
check("effort: 1 by call, 1 by definition (meta), 1 unresolved", w["effort"] == {"call": 1, "definition": 1, "unresolved": 1}, str(w))

tier = out["tier"]
check("tier journal: 4 lines read, 2 joined by tool_use_id, 2 not", (tier["rows"], tier["joined"], tier["unjoined"]) == (4, 2, 2), str(tier))
w45, w46 = tier["by_week"]["2026-W45"], tier["by_week"]["2026-W46"]
check("tier journal: week 45 holds the joined pair and the id-less line", w45["rows"] == 3 and w45["joined"] == 2, str(w45))
check("tier journal: would_refuse, actions and reasons counted per week",
      w45["would_refuse"] == 1 and w45["actions"] == {"warn": 1, "pass": 2}
      and w45["reasons"] == {"tier": 1, "tier-inert": 1, "tier-nodef": 1}, str(w45))
check("tier journal: an unjoined line takes its own timestamp's week", w46["rows"] == 1 and w46["joined"] == 0, str(w46))

rep = out["sequential_repeat_candidates"]
check("a 3-wide parallel group is not a repetition; one sequential repeat is",
      rep["candidates"] == 1 and rep["by_agent"] == {"seq-type": 1}, str(rep))

runs = {x["run_id"]: x for x in out["workflows"]}
check("workflow run id comes from the path", "wf_abc" in runs, str(list(runs)))
run = runs["wf_abc"]
check("a named agentType inside a workflow still belongs to its run", run["agents"] == 2)
check("run cost sums its agents (2.00 sonnet + 4.00 opus)", near(run["cost"]["total"], 6.0), str(run["cost"]))
check("(model, effort) mix is split by phase",
      {p: [(m["model"], m["effort"]) for m in mix] for p, mix in run["phases"].items()}
      == {"Build": [("claude-sonnet-5-5", "max")], "Review": [("claude-opus-5-5", "max")]})
check("a workflowPhase without a path segment is still a workflow run", "(no run id)" in runs)

text = subprocess.run([sys.executable, str(REPORT), "--projects", str(tmp)], capture_output=True, text=True)
check("the text report runs", text.returncode == 0 and "dispatches" in text.stdout, text.stderr.strip())
check("the text report has the tier section", "tier judge: 4 journal line(s)" in text.stdout and "would_refuse 1" in text.stdout, text.stdout[-600:])
check("no description or prompt text is printed",
      "same prompt" not in text.stdout and "priced p-opus" not in text.stdout)

# --- Fable 5.2 price, price age, drift warning -------------------------------
import importlib.util, datetime as _dt
spec = importlib.util.spec_from_file_location("usage_report", REPORT)
ur = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ur)

fable = tempfile.mkdtemp()
write(pathlib.Path(fable) / "projects" / "proj" / "f1.jsonl",
      [record("f-1", T.format(0), "claude-fable-5-2", usage(M, M, M, M, M), effort="high")])
rf = subprocess.run([sys.executable, str(REPORT), "--projects", str(pathlib.Path(fable) / "projects"), "--json"],
                    capture_output=True, text=True)
fo = json.loads(rf.stdout)
check("Fable 5.2 is priced: 8 + 0.20 + 10 + 16 + 40", near(fo["weeks"]["2026-W45"]["cost"]["total"], 74.2)
      and fo["unknown_models"] == {}, rf.stdout[:300])

new = tempfile.mkdtemp()
write(pathlib.Path(new) / "projects" / "proj" / "n1.jsonl",
      [record("n-1", T.format(0), "claude-opus-5-6", usage(M, M, M, M, M), effort="high"),
       record("n-2", T.format(1), "claude-sonnet-5-6", usage(M, M, M, M, M), effort="medium")])
rn = subprocess.run([sys.executable, str(REPORT), "--projects", str(pathlib.Path(new) / "projects"), "--json"],
                    capture_output=True, text=True)
no = json.loads(rn.stdout)
check("Opus 5.6 and Sonnet 5.6 are priced: 37.2 + 18.6", near(no["weeks"]["2026-W45"]["cost"]["total"], 55.8)
      and no["unknown_models"] == {}, rn.stdout[:300])
rn = subprocess.run([sys.executable, str(REPORT), "--projects", str(pathlib.Path(new) / "projects")],
                    capture_output=True, text=True)
check("the text report says when the prices were verified", "prices last verified 2026-12-21" in rn.stdout,
      rn.stdout[:600])

note = ur.price_age_note({"claude-opus-5-5"}, _dt.datetime(2027, 3, 1, tzinfo=_dt.timezone.utc))
check("prices older than 60 days ask for a re-check", note and "older than 60 days" in note, str(note))
note = ur.price_age_note({"claude-opus-5-5"}, _dt.datetime(2026, 12, 30, tzinfo=_dt.timezone.utc))
check("recent prices only name their date", note == "prices last verified 2026-12-21", str(note))

def slot(c):
    return {"cost": ur.Cost(0, 0, 0, c), "requests": 1}

def fake_week(main_pairs, agent_models):
    return {"main": {"cost": ur.Cost(0, 0, 0, sum(x["cost"].total for x in main_pairs.values())),
                     "requests": 1},
            "main_pairs": main_pairs, "agent_models": agent_models}

check("noise on the main thread (under 10%) draws no warning",
      ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(95), ("claude-opus-5-5", "high"): slot(5)}, {})) == [])
lines = ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(60), ("claude-opus-5-5", "max"): slot(40)}, {}))
check("a main-thread pair with 40% of the cost is named", len(lines) == 1 and "max" in lines[0], str(lines))
# 0.10 * (0.30 + 2.70) is 0.30000000000000004, 0.01 * (0.35 + 34.65) is 0.35000000000000003
lines = ur.drift_lines(fake_week({("claude-opus-5-6", "medium"): slot(2.70), ("claude-opus-5-6", "high"): slot(0.30)}, {}))
check("a main-thread pair at 10% exactly is named", len(lines) == 1 and "high" in lines[0], str(lines))
check("a pair just under 10% is not", ur.drift_lines(fake_week({("claude-opus-5-6", "medium"): slot(2.7001),
      ("claude-opus-5-6", "high"): slot(0.2999)}, {})) == [])
lines = ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(10)},
                                 {("a-worker", "claude-sonnet-5-5", "medium"): slot(34.65),
                                  ("a-odd", "claude-sonnet-5-5", "max"): slot(0.35)}))
check("a subagent pair at 1% exactly is named", len(lines) == 1 and "a-odd" in lines[0], str(lines))
lines = ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(10)},
                                 {("a-worker", "claude-sonnet-5-5", "medium"): slot(1),
                                  ("a-review", "claude-opus-5-5", "high"): slot(1),
                                  ("a-odd", "claude-sonnet-5-5", "max"): slot(3)}))
check("several subagent pairs inside the tier table draw no warning; one outside is named",
      len(lines) == 1 and "a-odd" in lines[0] and "outside the tier table" in lines[0], str(lines))
lines = ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(10)},
                                 {("fork", "claude-fable-5-2", "high"): slot(9),
                                  ("Plan", "claude-fable-5-2", "high"): slot(5),
                                  ("web-fetch", "claude-haiku-5-5", "medium"): slot(4)}))
check("web-fetch, a fork and plan mode are never outside the table", lines == [], str(lines))
lines = ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(10)},
                                 {("a-small", "claude-haiku-5-5", "max"): slot(0.5),
                                  ("a-mid", "claude-sonnet-5-5", "max"): slot(20),
                                  ("a-big", "claude-opus-5-5", "max"): slot(80)}))
check("the pairs worth 1% are on one line, most expensive first", len(lines) == 1 and "a-small" not in lines[0]
      and 0 < lines[0].find("a-big") < lines[0].find("a-mid"), str(lines))
lines = ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(10)},
                                 {("a-one", "claude-sonnet-5-5", "max"): slot(0.6),
                                  ("a-two", "claude-sonnet-5-5", "max"): slot(0.6),
                                  ("a-worker", "claude-sonnet-5-5", "medium"): slot(98.8)}))
check("a pair worth 1% over several agents is named, with each of them",
      len(lines) == 1 and "a-one" in lines[0] and "a-two" in lines[0], str(lines))
lines = ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(10)},
                                 {("claude-code-guide", "claude-opus-5-5", "max"): slot(5),
                                  ("a-worker", "claude-opus-5-5", "max"): slot(0.01)}))
check("an exempt agent is no drift on another model, and does not weigh in the pair of the others", lines == [], str(lines))
check("an absent tier table draws no subagent warning",
      ur.drift_lines(fake_week({("claude-opus-5-5", "medium"): slot(10)},
                               {("a-odd", "claude-sonnet-5-5", "max"): slot(3)}),
                     pathlib.Path("/nonexistent/tier-table.tsv")) == [])

print("FAILED" if fails else "all ok")
sys.exit(1 if fails else 0)
