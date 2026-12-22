// test_issue_verdicts.mjs — the verdicts of kodflow-review:ktn-issues as a workflow.
//
// The script runs here with the agents faked: who is asked what and on which
// model, that the second agent is not told the verdict, and what a found case,
// a silent agent or a missing proof does to it.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const P = new URL("../../plugins/kodflow-review/", import.meta.url);
const source = readFileSync(new URL("workflows/issue-verdicts.js", P), "utf8");
const triage = readFileSync(new URL("skills/ktn-issues/triage.md", P), "utf8");

const AsyncFunction = (async () => {}).constructor;
async function run(args, answers = {}) {
  const calls = [], logs = [];
  let running = 0, most = 0;
  const agent = async (prompt, opts) => {
    calls.push({ prompt, ...opts });
    most = Math.max(most, ++running);
    await new Promise((r) => setTimeout(r, opts.label === "judge #1" ? 20 : 2));
    running--;
    const a = answers[opts.label];
    if (a instanceof Error) throw a;
    if (a !== undefined) return a;
    return opts.phase === "Judge" ? judged("legitimate") : none;
  };
  const parallel = (thunks) => Promise.all(thunks.map(async (t) => { try { return await t(); } catch { return null; } }));
  const body = source.replace("export const meta", "const meta");
  const result = await new AsyncFunction("args", "agent", "parallel", "phase", "log", body)(
    args, agent, parallel, () => {}, (m) => logs.push(m));
  return { result, calls, logs, most };
}
const judged = (verdict, more = {}) => ({
  verdict, rule: "RULE-X", shape: "s", precedent: "-", reason: "SECRET-REASON", reproduction: "/s/scratch/1/repro.go",
  finding: "f", rewrite: "/s/scratch/1/rewrite.go", rewrite_lint: "0 findings", rewrite_clean: true,
  also_silenced: "wrong code", ...more,
});
const none = { found: false, kind: "none", instance: "", proof: "", tried: "two shapes", clean_rewrite: "", other_defect: "" };
const base = { state: "/s", tree: "/r", rules: "/p/triage.md", linter: "/s/bin/base", commit: "abc1234", numbers: [1, 2] };
const one = async (j, c, more = {}) => (await run({ ...base, numbers: [1], ...more }, { "judge #1": j, "challenge #1": c })).result.verdicts[0];

test("every issue is judged, only the lazy ones are challenged, on a review model", async () => {
  const { calls, result } = await run(base, { "judge #2": judged("lazy") });
  assert.deepEqual(calls.map((c) => [c.label, c.model, c.effort]).sort(), [
    ["challenge #2", "opus", "high"], ["judge #1", "opus", "high"], ["judge #2", "opus", "high"]]);
  assert.deepEqual(result.verdicts.map((v) => [v.number, v.verdict, v.closable]), [[1, "legitimate", undefined], [2, "lazy", true]]);
});

test("the judge gets the method, the precedents and the binary", async () => {
  const { calls } = await run({ ...base, wrapper: "heavy --" });
  for (const part of ["/p/triage.md", "/s/precedents.tsv", "/s/scratch/1/issue.json", "/s/bin/base", "abc1234", "heavy --"])
    assert.ok(calls[0].prompt.includes(part), part);
  assert.doesNotMatch(calls[0].prompt, /undefined|\[object/);
  assert.ok(triage.includes("### Verdict for a `rule` issue"), "the section the judge is sent to exists");
});

test("the second agent is told neither the verdict nor the reasoning", async () => {
  const { calls } = await run({ ...base, numbers: [1] }, { "judge #1": judged("lazy") });
  const { prompt } = calls[1];
  assert.doesNotMatch(prompt, /lazy|SECRET-REASON|verdict|precedent|undefined/i);
  assert.ok(prompt.includes("/s/scratch/1/repro.go") && prompt.includes("/s/scratch/1/rewrite.go") && prompt.includes("/s/scratch/1/challenge/"));
});

test("a proven case turns the verdict, an unproven one only holds the closure", async () => {
  const c = { found: true, kind: "worse", instance: "/i.go", proof: "loses the lock", tried: "", clean_rewrite: "", other_defect: "" };
  const turned = await one(judged("lazy"), c);
  assert.deepEqual([turned.verdict, turned.overturned, turned.closable], ["legitimate", true, undefined]);
  assert.equal(turned.unproven, undefined);
  for (const gap of [{ reproduction: "" }, { finding: " " }]) {
    const line = await one(judged("lazy", gap), c);
    assert.deepEqual([line.verdict, line.overturned, line.unproven], ["legitimate", true, true]);
  }
  const held = await one(judged("lazy"), { ...c, proof: " " });
  assert.deepEqual([held.verdict, held.closable], ["lazy", false]);
  for (const unproven of [{ ...none, found: true }, { ...c, instance: "" }, { ...c, kind: "none" }]) {
    const line = await one(judged("lazy"), unproven);
    assert.deepEqual([line.verdict, line.closable], ["lazy", false]);
  }
});

test("a verdict without its reproduction or its output is marked", async () => {
  for (const verdict of ["legitimate", "obsolete"]) {
    assert.equal((await one(judged(verdict))).unproven, undefined);
    assert.equal((await one(judged(verdict, { reproduction: "" }))).unproven, true);
    assert.equal((await one(judged(verdict, { finding: " " }))).unproven, true);
  }
  assert.equal((await one(judged("needs-info", { reproduction: "", finding: "" }))).unproven, undefined);
  assert.equal((await one(judged("feature", { finding: "" }))).unproven, undefined);
});

test("a missed finding is a report like another", async () => {
  const { calls } = await run({ ...base, numbers: [1] });
  const prompt = calls[0].prompt.replace(/\s+/g, " ");
  assert.match(prompt, /"obsolete" when what the issue reports no longer happens/);
  assert.match(prompt, /now printed for a false negative/);
  assert.match(prompt, /smallest file that shows the reported behaviour/);
  assert.match(triage, /^\| `rule` \|.*false negative/m);
  assert.match(triage, /^\| The rule misses code .*\| `legitimate` \|$/m);
});

test("flagged overturns only when no rewrite of the instance lints clean", async () => {
  const c = { ...none, found: true, kind: "flagged", instance: "/i.go", proof: "RULE-Y", other_defect: "RULE-Y /i.go" };
  const kept = await one(judged("lazy"), { ...c, clean_rewrite: "/c.go" });
  assert.deepEqual([kept.verdict, kept.closable, kept.challenge.other_defect], ["lazy", true, "RULE-Y /i.go"]);
  const turned = await one(judged("lazy"), c);
  assert.deepEqual([turned.verdict, turned.overturned], ["legitimate", true]);
});

test("an issue the setup prevents is missing, with its reason", async () => {
  const { result, calls } = await run({ ...base, numbers: [1] }, { "judge #1": judged("not-judged", { reason: "no linter" }) });
  assert.deepEqual([result.verdicts, result.missing, calls.length], [[], [{ number: 1, reason: "no linter" }], 1]);
});

test("nothing closes without a challenge, a linted rewrite and the wrong code", async () => {
  assert.equal((await one(judged("lazy"), null)).why_not, "no challenge");
  assert.equal((await one(judged("lazy"), new Error("dead"))).why_not, "no challenge");
  assert.equal((await one(judged("lazy", { rewrite_lint: "" }), none)).why_not, "no linted rewrite");
  assert.equal((await one(judged("lazy", { rewrite_lint: "3 findings", rewrite_clean: false }), none)).why_not, "the rewrite does not lint clean");
  assert.match((await one(judged("lazy", { also_silenced: "" }), none)).why_not, /^no wrong code/);
  for (const gap of [{ reproduction: "" }, { finding: " " }]) {
    const line = await one(judged("lazy", gap), none);
    assert.deepEqual([line.closable, line.why_not, line.unproven], [false, "no reproduction or finding", true]);
  }
  assert.equal((await one(judged("lazy"), none)).unproven, undefined);
});

test("an issue without a verdict is named, the others go on", async () => {
  const { result, logs } = await run({ ...base, numbers: [1, 2, 3] }, { "judge #1": null, "judge #2": new Error("dead") });
  assert.deepEqual(result.missing, [{ number: 1, reason: "no answer" }, { number: 2, reason: "no answer" }]);
  assert.deepEqual(result.verdicts.map((v) => v.number), [3]);
  assert.ok(logs.some((l) => l.includes("#1, #2")));
});

test("the cap holds, and a slow issue does not hold the others", async () => {
  const numbers = Array.from({ length: 9 }, (_, i) => i + 1);
  const { calls, most } = await run({ ...base, numbers, atOnce: 2 });
  assert.equal(calls.length, 9);
  assert.equal(most, 2);
  assert.equal((await run({ ...base, numbers })).most, 3);
  const slow = await run(base, { "judge #2": judged("lazy") });
  assert.deepEqual(slow.calls.map((c) => c.label), ["judge #1", "judge #2", "challenge #2"]);
});

test("a call without its inputs is refused", async () => {
  for (const bad of [{ state: "" }, { linter: undefined }, { linter: "ktn-linter" }, { tree: "r" }, { rules: undefined }, { numbers: [] }, { numbers: ["1"] }, { numbers: [1, 1] }, { atOnce: 0 }])
    await assert.rejects(run({ ...base, ...bad }), /issue-verdicts needs|atOnce/);
  assert.equal((await run({ ...base, linter: "C:/bin/l.exe" })).result.verdicts.length, 2);
  assert.equal((await run(JSON.stringify(base))).result.verdicts.length, 2);
});
