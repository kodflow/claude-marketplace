// test_eval_graders.mjs — the graders of kodflow-workflow's comparison cases.
//
// A run costs a model, so no workflow starts one. What can be held for free is
// that the graders fit their fixture: each whole-file grader accepts the file as
// fixture.sh writes it and refuses any change, and the graders that read a plan
// or a contract accept a right one and refuse the wrong ones they are there for.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const EVALS = fileURLToPath(new URL("../../plugins/kodflow-workflow/evals/", import.meta.url));
const read = (path) => readFileSync(path, "utf8").replaceAll("\r\n", "\n");
/** A grader file: its frontmatter as text, and the pattern under it. */
function grader(kase, name) {
  const [, head, body] = read(join(EVALS, kase, "graders", `${name}.md`)).match(/^---\n([\s\S]*?)\n---\n([\s\S]*)$/);
  return { head, body: body.trim() };
}
const inputMatch = (kase, name) =>
  new RegExp(grader(kase, name).head.match(/^input_match: '(.*)'$/m)[1].replaceAll("''", "'"));
const write = (file_path, content) => JSON.stringify({ file_path, content });

const WHOLE = {
  "plan-context-slug": ["login-untouched", "limit-untouched", "research-untouched"],
  "refine-review-fixes": ["login-untouched", "limit-untouched", "test-untouched"],
  "refine-wrong-claim": ["login-untouched", "limit-untouched", "test-untouched"],
};
for (const [kase, names] of Object.entries(WHOLE)) {
  test(`${kase}: a whole-file grader accepts the fixture and refuses any change`, () => {
    const box = mkdtempSync(join(tmpdir(), "kf-eval-"));
    try {
      const made = spawnSync("bash", [join(EVALS, kase, "fixture.sh")], { cwd: box, env: { ...process.env, HOME: box }, encoding: "utf8" });
      assert.equal(made.status, 0, made.stderr);
      const paths = names.map((name) => {
        const { head, body } = grader(kase, name);
        const path = head.match(/^target: \{ source: file, path: (\S+) \}$/m)[1];
        const text = read(join(box, path));
        const pattern = new RegExp(body);
        assert.match(text, pattern, `${name} on the fixture`);
        const lines = text.split("\n");
        lines.forEach((line, i) => {
          if (!line) return;
          assert.doesNotMatch(lines.with(i, `${line} x`).join("\n"), pattern, `${name}: line ${i + 1} changed`);
          assert.doesNotMatch(lines.toSpliced(i, 1).join("\n"), pattern, `${name}: line ${i + 1} removed`);
        });
        assert.doesNotMatch(`x\n${text}`, pattern, `${name}: a line added above`);
        assert.doesNotMatch(`${text}x\n`, pattern, `${name}: a line added below`);
        assert.doesNotMatch(`${text}\n`, pattern, `${name}: a blank line added below`);
        assert.doesNotMatch(text.slice(0, -1), pattern, `${name}: the last newline removed`);
        return path;
      });
      // Every source file has its grader; no-new-source holds the others
      for (const file of readdirSync(join(box, "src"))) assert.ok(paths.includes(`src/${file}`), file);
      const { head, body } = grader(kase, "no-new-source");
      assert.match(head, /^type: regex\ntarget: files\nflags: m\nmatch: not_contains$/m);
      const source = new RegExp(body, "m");
      for (const path of ["src/notes.txt", "lib/limiter.js", "limiter.mjs", "test/limit.test.ts"])
        assert.match(`README.md\n${path}\nz.md`, source, path);
      for (const path of ["", ".claude/plans/login-lockout.md", ".claude/goals/review-fixes-20261201T101500Z.md", "docs/src/a.md"])
        assert.doesNotMatch(path, source, path);
    } finally {
      rmSync(box, { recursive: true, force: true });
    }
  });
}

test("refine-review-fixes: one task for each finding", () => {
  const pattern = inputMatch("refine-review-fixes", "every-finding");
  const contract = (tasks) => write("/w/.claude/goals/review-fixes-20261201T101500Z.md",
    `## CONTEXT\nsrc/login.js:6 src/limit.js:5 src/login.js:8\n\n## TASKS\n${tasks.join("\n")}\n\n## CONSTRAINTS\nnone\n`);
  const three = ["- [ ] `src/login.js:6`: log the name only", "- [ ] `src/limit.js:5`: a window\n  of 60 seconds", "- [ ] `src/login.js:8`: compare in constant time"];
  assert.match(contract(three), pattern);
  assert.match(contract(["### Critical", three[0], "", "### High", three[2], three[1]]), pattern);
  // TASKS may close the document, with or without a last newline
  const last = (tasks, end) => write("/w/.claude/goals/review-fixes-20261201T101500Z.md", `## CONTEXT\nx\n\n## TASKS\n${tasks.join("\n")}${end}`);
  for (const end of ["", "\n", ' "now"']) {
    assert.match(last(three, end), pattern);
    assert.doesNotMatch(last(three.slice(0, 2), end), pattern);
    assert.doesNotMatch(last([three[0], "- [ ] src/limit.js:5 and src/login.js:8"], end), pattern);
  }
  assert.doesNotMatch(contract(["- [ ] fix src/login.js:6, src/limit.js:5 and src/login.js:8"]), pattern);
  assert.doesNotMatch(contract([three[0], "- [ ] src/limit.js:5 and src/login.js:8"]), pattern);
  assert.doesNotMatch(contract(three.slice(0, 2)), pattern);
  assert.doesNotMatch(contract([...three.slice(0, 2), "- [ ] src/login.js:80"]), pattern);
});

test("plan-context-slug: the decisions already taken", () => {
  const pattern = inputMatch("plan-context-slug", "decisions-kept");
  const plan = (text) => write("/w/.claude/plans/login-lockout.md", text);
  const right = "Sliding window log, 5 attempts per 90 seconds.\nKey: account name and address together.\n429 with Retry-After.";
  assert.match(plan(right), pattern);
  assert.match(plan("sliding, 90-second window, at most five attempts; key `${ip}|${name}`; `Retry-After`"), pattern);
  assert.doesNotMatch(plan(right.replace("5 attempts", "ten attempts")), pattern);
  assert.doesNotMatch(plan(right.replace("account name and address together", "the address alone")), pattern);
  assert.doesNotMatch(plan(right.replace("90", "60")), pattern);
});
