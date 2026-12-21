// test_panel.mjs — the debate round kodflow-workflow ships as a workflow.
//
// The script runs here with the workflow's hooks replaced by fakes: what each
// reviewer is asked, with which model, and how the answers are numbered.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const W = new URL("../../plugins/kodflow-workflow/", import.meta.url);
const source = readFileSync(new URL("workflows/panel.js", W), "utf8");
const debate = readFileSync(new URL("skills/challenge/debate.md", W), "utf8");
const flat = (s) => s.replace(/\s+/g, " ");

const AsyncFunction = (async () => {}).constructor;
async function run(args, answer = () => ({ objections: [], prior: [] })) {
  const calls = [], logs = [];
  const agent = async (prompt, opts) => {
    calls.push({ prompt, ...opts });
    return answer(opts.label);
  };
  const parallel = (thunks) => Promise.all(thunks.map((t) => t().catch(() => null)));
  const body = source.replace("export const meta", "const meta");
  const result = await new AsyncFunction("args", "agent", "parallel", "phase", "log", body)(
    args, agent, parallel, () => {}, (m) => logs.push(m));
  return { result, calls, logs };
}
const lens = (name) => ({ name });
const go = { name: "developer-specialist-go", agentType: "kodflow-specialists:developer-specialist-go" };
const base = { plan: "/s/plan-r1.md", scratch: "/s", reviewers: [lens("architect"), lens("sceptic"), go] };
const objection = (claim) => ({ severity: "minor", claim, evidence: "p:1", remedy: "r", consulted: [], unverified: [] });

test("a lens states its model and effort, a specialist keeps its own", async () => {
  const { calls } = await run(base);
  assert.deepEqual(calls.map((c) => [c.label, c.model, c.effort, c.agentType]), [
    ["architect", "opus", "high", undefined],
    ["sceptic", "opus", "high", undefined],
    [go.name, undefined, undefined, go.agentType],
  ]);
});

test("a brief names the plan, the lens and the reviewer's own directory", async () => {
  const { calls } = await run({ ...base, constraints: ["C1 no network", "C2 no cgo"], decisions: "keep SQLite" });
  for (const c of calls) {
    assert.match(c.prompt, /^Plan review mode\nRead \/s\/plan-r1\.md first, whole/);
    assert.ok(c.prompt.includes(`Scratch directory: /s/${c.label}\n`));
    assert.ok(c.prompt.includes("C1 no network\nC2 no cgo") && c.prompt.includes("keep SQLite"));
    assert.doesNotMatch(c.prompt, /undefined|\[object|<[$a-z]/);
  }
  assert.ok(calls[0].prompt.includes("Is the shape right?"));
  assert.ok(calls[2].prompt.includes("Is this correct in your technology?"));
});

test("objections are numbered across reviewers and keep their author", async () => {
  const { result, logs } = await run({ ...base, round: 2 }, (name) =>
    name === "sceptic" ? null : { objections: [objection(`${name} a`), objection(`${name} b`)], prior: [] });
  assert.deepEqual(result.objections.map((o) => [o.id, o.by]), [
    ["R2-1", "architect"], ["R2-2", "architect"], ["R2-3", go.name], ["R2-4", go.name],
  ]);
  assert.deepEqual(result.missing, ["sceptic"]);
  assert.deepEqual(logs, ["did not review: sceptic"]);
});

test("an id or an author in the answer replaces neither", async () => {
  const own = { id: "1", by: "me" };
  const { result } = await run(base, () => ({ objections: [{ ...own, ...objection("a") }],
    prior: [{ id: "R1-1", by: "me", verdict: "fixed", reason: "r" }] }));
  assert.deepEqual(result.objections.map((o) => [o.id, o.by]),
    [["R1-1", "architect"], ["R1-2", "sceptic"], ["R1-3", go.name]]);
  assert.deepEqual(result.prior.map((p) => [p.id, p.by]),
    [["R1-1", "architect"], ["R1-1", "sceptic"], ["R1-1", go.name]]);
});

test("the answer schema refuses other fields", async () => {
  const { objections, prior } = (await run(base)).calls[0].schema.properties;
  assert.equal(objections.items.additionalProperties, false);
  assert.equal(prior.items.additionalProperties, false);
});

test("a list of objects reaches the reviewers as text", async () => {
  const { calls } = await run({ ...base,
    sources: [{ topic: "systemd.socket", url: "https://x.test/s", purpose: "accept rules" }],
    records: [{ path: "docs/adr/1.md", purpose: "why" }, "docs/threat.md"] });
  for (const c of calls) {
    assert.ok(c.prompt.includes("Reference sources:\nsystemd.socket — https://x.test/s — accept rules\n"));
    assert.ok(c.prompt.includes("Project records:\ndocs/adr/1.md — why\ndocs/threat.md\n"));
    assert.doesNotMatch(c.prompt, /\[object/);
  }
});

test("the reading order is given, and has a default", async () => {
  assert.ok((await run(base)).calls[0].prompt.includes("Reading order: the plan, then the files it names\n"));
  assert.ok((await run({ ...base, order: ["plan", "triage"] })).calls[0].prompt.includes("Reading order: plan\ntriage\n"));
});

test("a reviewer given by name alone is one, without a name it is refused", async () => {
  const { calls } = await run({ ...base, reviewers: ["architect"] });
  assert.deepEqual(calls.map((c) => c.label), ["architect"]);
  assert.ok(calls[0].prompt.includes("Is the shape right?") && calls[0].prompt.includes("/s/architect\n"));
  await assert.rejects(run({ ...base, reviewers: [{ lens: "x" }] }), /a name for every reviewer/);
});

test("no record of earlier rounds is an empty one", async () => {
  assert.equal((await run({ ...base, round: 2, prior: null })).calls.length, 3);
});

test("round 2 hands every reviewer the record, and its own claims to judge", async () => {
  const prior = [
    { id: "R1-1", disposition: "accepted", claim: "merged claim", remedy: "add a lock", where: "S2",
      by: [{ name: "architect", claim: "the architect's words" }, "sceptic"] },
    { id: "R1-2", disposition: "rejected", claim: "no rollback", remedy: "write one", where: "S4 has it", by: go.name },
  ];
  const { calls, result } = await run({ ...base, plan: "/s/plan-r2.md", round: 2, prior }, (name) =>
    ({ objections: [], prior: [{ id: "R1-1", verdict: "fixed", reason: name }] }));
  const own = (c) => c.prompt.split("Your objections by triage ID:\n")[1].split("\nIn \"prior\"")[0];
  assert.equal(own(calls[0]), "R1-1: the architect's words");
  assert.equal(own(calls[1]), "R1-1: merged claim");
  assert.equal(own(calls[2]), "R1-2: no rollback");
  for (const c of calls) {
    assert.ok(c.prompt.includes("R1-1 [accepted] merged claim | remedy: add a lock | S2"));
    assert.ok(c.prompt.includes("/s/plan-r1.md") && c.prompt.includes("/s/triage-r1.md"));
  }
  assert.deepEqual(result.prior.map((p) => p.by), ["architect", "sceptic", go.name]);
});

test("a reviewer that leaves out a verdict on an ID of its own is missing", async () => {
  const prior = [
    { id: "R1-1", disposition: "accepted", claim: "a", remedy: "r", where: "S1", by: ["architect", "sceptic"] },
    { id: "R1-2", disposition: "accepted", claim: "b", remedy: "r", where: "S2", by: "sceptic" },
  ];
  const fixed = (id) => ({ id, verdict: "fixed", reason: "r" });
  const round2 = (answers) => run({ ...base, round: 2, prior }, (name) =>
    ({ objections: name === "sceptic" ? [objection("new")] : [], prior: (answers[name] || []).map(fixed) }));

  const partial = await round2({ architect: ["R1-1"], sceptic: ["R1-1"] });
  assert.deepEqual(partial.result.missing, ["sceptic"]);
  assert.deepEqual(partial.result.unjudged, [{ by: "sceptic", ids: ["R1-2"] }]);
  assert.deepEqual(partial.logs, ["no verdict from sceptic on R1-2"]);
  assert.deepEqual(partial.result.objections.map((o) => o.by), ["sceptic"]);
  assert.deepEqual(partial.result.prior.map((p) => [p.id, p.by]), [["R1-1", "architect"], ["R1-1", "sceptic"]]);

  // The verdict on an ID of somebody else does not replace its own
  assert.deepEqual((await round2({ architect: ["R1-2"], sceptic: ["R1-1", "R1-2"] })).result.missing, ["architect"]);

  // A specialist with no ID owes nothing; in round 1 nobody does
  const whole = await round2({ architect: ["R1-1"], sceptic: ["R1-2", "R1-1"] });
  assert.deepEqual([whole.result.missing, whole.result.unjudged, whole.logs], [[], [], []]);
  assert.deepEqual((await run({ ...base, prior })).result.missing, []);

  // One that did not answer at all is said once
  const silent = await run({ ...base, round: 2, prior }, (name) =>
    name === "sceptic" ? null : { objections: [], prior: [fixed("R1-1")] });
  assert.deepEqual([silent.result.missing, silent.result.unjudged], [["sceptic"], []]);
  assert.deepEqual(silent.logs, ["did not review: sceptic"]);
});

test("arguments given as text are read, missing ones refused", async () => {
  assert.equal((await run(JSON.stringify(base))).calls.length, 3);
  await assert.rejects(run({ plan: "/s/p.md", scratch: "/s", reviewers: [] }), /needs plan, scratch and reviewers/);
  await assert.rejects(run(undefined), /needs plan, scratch and reviewers/);
});

// The workflow and the hand-made dispatch give the same rules.
test("the brief keeps the rules of debate.md", async () => {
  const { calls } = await run({ ...base, round: 2, prior: [] });
  const prompt = flat(calls[0].prompt), doc = flat(debate);
  for (const rule of [
    "Plan review mode",
    "Reading order: ",
    "Everything else in the plan is the plan's own choice, open to objection.",
    "and the only place you may write, and only what your Command scope allows",
    "never install through that link",
    "compare each change it proposes with the current text before objecting",
    "a login never runs",
    "never from your memory of earlier rounds",
    "These verdicts do not count against the budget below",
    "do not raise it again as a new objection",
    "remedy right but mis-scoped",
    "fix right in one part, wrong in another",
    "fix recorded as applied in the triage but absent from the plan text",
    "a new fact on an ID you reopen",
    "BY an accepted fix is a reopen of that ID, not a new objection",
    "a defect born where a later plan step meets a fix",
    "a defect one ID's fix makes in text another ID's remedy owns",
    "or an authoritative outside source that does, naming the topic it settles",
    "keep the most severe; never shorten a field to fit more",
  ]) {
    assert.ok(doc.includes(rule), `debate.md lost: ${rule}`);
    assert.ok(prompt.includes(rule), `panel.js lost: ${rule}`);
  }
  for (const q of ["Is the shape right? Boundaries, coupling, what this makes hard later.",
                   "What is assumed and unproven? Where does this fail?",
                   "What happens at 3am? Rollback, migration, blast radius, observability."])
    assert.ok(doc.includes(q) && source.includes(q), q);
});

// A line range that is wrong sends a partial read to the wrong section.
test("the contents of debate.md give the right lines", () => {
  const lines = debate.replace(/\r/g, "").split("\n");
  const entries = [...debate.matchAll(/^ *- (.+): (\d+)-(\d+)$/gm)];
  let fenced = false;
  const heads = lines.flatMap((l, i) => {
    if (l.startsWith("```")) fenced = !fenced;
    return !fenced && /^###? /.test(l) ? [[l.replace(/^#+ /, ""), i + 1]] : [];
  });
  const want = heads.map(([t, at], i) => [t, at, i + 1 < heads.length ? heads[i + 1][1] - 1 : lines.length - 1]);
  assert.deepEqual(entries.map((e) => [e[1], +e[2], +e[3]]), want);
});
