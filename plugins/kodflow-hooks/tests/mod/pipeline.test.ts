// pipeline.test.ts — the Bash pipeline's pure modules, under `claude plugin
// test`: the policies' order and failures, the output filter, the secret
// veil, the shell reader, and the invariants over the whole module. Credential shapes are assembled at run time: this file must not
// carry one itself (scripts/sanitize.py).
import { test, expect } from "claude-code/testing";
import { runBash, type Policies } from "../../hooks/mod/pipeline.ts";
import {
  BYTE_READS,
  compress,
  filterResult,
  readsBytes,
} from "../../hooks/mod/filter.ts";
import {
  entropy,
  exempt,
  veil,
  veilResult,
} from "../../hooks/mod/veil.ts";
import { parse, argvOf, ansiC } from "../../hooks/mod/shell.ts";
import { withLease } from "../../hooks/mod/guards.ts";

// ---------------------------------------------------------------------------
// The pipeline: order and fault injection, one policy at a time
// ---------------------------------------------------------------------------

const R = {
  ref: 1,
  result: {
    stdout: "out",
    stderr: "",
    interrupted: false,
    isImage: false,
    noOutputExpected: false,
  },
  text: "out",
};

function policies(over: Partial<Policies> = {}) {
  const log: string[] = [];
  const p: Policies = {
    guards: async () => undefined,
    filter: async (r) => r,
    log: (policy, decision) => log.push(`${policy}:${decision}`),
    ...over,
  };
  return { p, log };
}

async function play(over: Partial<Policies>) {
  let ran = 0;
  const { p, log } = policies(over);
  const out = await runBash(async () => {
    ran++;
    return R;
  }, p);
  return { out, ran, log };
}

const boom = async (): Promise<never> => {
  throw new Error("injected");
};

test("policies run in order: guards, the call, the filter", async () => {
  const seen: string[] = [];
  const { p } = policies({
    guards: async () => (seen.push("guards"), undefined),
    filter: async (r) => (seen.push("filter"), r),
  });
  await runBash(async () => (seen.push("next"), R), p);
  expect(seen).toEqual(["guards", "next", "filter"]);
});

test("a failing guard policy is logged and the call goes on", async () => {
  const { out, ran, log } = await play({ guards: boom });
  expect(ran).toBe(1);
  expect(out).toBe(R);
  expect(log).toEqual(["guards:error"]);
});

test("a failing filter returns r untouched", async () => {
  const { out, ran, log } = await play({ filter: boom });
  expect(ran).toBe(1);
  expect(out).toBe(R);
  expect(log).toEqual(["filter:error"]);
});

test("a guard refusal stops the line, the call never runs", async () => {
  const deny = { deny: "no" };
  const { out, ran } = await play({ guards: async () => deny });
  expect(out).toBe(deny);
  expect(ran).toBe(0);
});

// ---------------------------------------------------------------------------
// L3 · the output filter
// ---------------------------------------------------------------------------

const STATUS = [
  "On branch feat/x",
  "Changes not staged for commit:",
  '  (use "git add <file>..." to update what will be committed)',
  '  (use "git restore <file>..." to discard changes in working directory)',
  "\tmodified:   a.txt",
  "",
  "",
  "Untracked files:",
  '  (use "git add <file>..." to include in what will be committed)',
  "\tb.txt",
  "",
  'no changes added to commit (use "git add" and/or "git commit -a")',
  "",
].join("\n");

const bash = (stdout: string, extra: Record<string, unknown> = {}) => ({
  ref: 7,
  text: stdout,
  isReadOnly: true,
  result: {
    stdout,
    stderr: "",
    interrupted: false,
    isImage: false,
    noOutputExpected: false,
    ...extra,
  },
});

test("git status: the hints go, every path stays, every other key is kept", () => {
  const r = bash(STATUS);
  const out: any = filterResult("git status", r);
  expect(out).not.toBe(r);
  expect(out.result.stdout).not.toContain("(use ");
  expect(out.result.stdout).toContain("modified:   a.txt");
  expect(out.result.stdout).toContain("b.txt");
  expect(out.result.stdout).toContain("no changes added to commit");
  expect(Object.keys(out).sort()).toEqual(Object.keys(r).sort());
  expect(Object.keys(out.result).sort()).toEqual(Object.keys(r.result).sort());
  expect(out.ref).toBe(7);
  expect(out.result.stderr).toBe("");
});

test("git log: one header line a commit, the message kept", () => {
  const sha = "a".repeat(40);
  const log = `commit ${sha} (HEAD -> main)\nAuthor: Ann <ann@example.invalid>\nDate:   Mon Oct 13 21:50:00 2026 +0200\n\n    feat: one\n\n    body line\n\ncommit ${"b".repeat(40)}\nMerge: 1 2\nAuthor: Bob <b@example.invalid>\nDate:   Sun Oct 12 10:00:00 2026 +0200\n\n    fix: two\n`;
  const out = compress("git log", log)!;
  expect(out).toContain(`${"a".repeat(12)} (HEAD -> main) · Ann · Mon Oct 13`);
  expect(out).toContain("  feat: one");
  expect(out).toContain("  body line");
  expect(out).toContain("fix: two");
  expect(out.length).toBeLessThan(log.length);
  expect(compress("git log --oneline", log)).toBeUndefined();
  expect(compress("git log -p", log)).toBeUndefined();
});

test("git diff: index lines go, the hunks stay", () => {
  const d =
    "diff --git a/x b/x\nindex 0123abc..4567def 100644\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n";
  const out = compress("git diff", d)!;
  expect(out).not.toContain("index 0123abc");
  expect(out).toContain("+b");
  expect(compress("git diff --stat", d)).toBeUndefined();
});

test("ls -l, find and grep -rn are compressed; plain forms are left alone", () => {
  const ls =
    "total 8\n-rw-r--r--  1 ann  staff  1272 Oct 13 21:50 beat.sh\ndrwxr-xr-x  8 ann  staff   256 Oct 13 21:50 lib\n";
  expect(compress("ls -la", ls)).toBe(
    "-rw-r--r-- 1272 Oct 13 21:50 beat.sh\ndrwxr-xr-x 256 Oct 13 21:50 lib\n",
  );
  expect(compress("ls", "a\nb\n")).toBeUndefined();
  const files =
    Array.from({ length: 30 }, (_, i) => `./src/deep/dir/f${i}.ts`).join("\n") +
    "\n";
  const f = compress("find . -name '*.ts'", files)!;
  expect(f.startsWith("./src/deep/dir/\n  f0.ts\n")).toBe(true);
  expect(compress("find . -name x -exec rm {} ;", files)).toBeUndefined();
  const hits =
    Array.from(
      { length: 25 },
      (_, i) => `src/a.ts:${i + 1}:const x${i} = 1`,
    ).join("\n") + "\n";
  const g = compress("grep -rn x src", hits)!;
  expect(g.startsWith("src/a.ts\n  1: const x0 = 1\n")).toBe(true);
  expect(compress("grep -rn -A2 x src", hits)).toBeUndefined();
  expect(compress("grep -n x a.ts", hits)).toBeUndefined();
});

// The "bytes" corpus: reads whose every byte counts are returned as they
// came, whatever their output looks like.
const BYTES_CORPUS = [
  "cat a.txt",
  "head -n 5 a.txt",
  "tail -f log",
  "sed -n 1,5p a.txt",
  "diff a b",
  "git show HEAD:a.txt",
  "git cat-file -p HEAD",
  "git -C x show HEAD",
  "git status && cat a.txt",
  "rtk proxy cat a.txt",
  "sudo cat /etc/hosts",
  "awk '{print}' f",
  "jq . f.json",
  "base64 -d f",
  "xxd f",
];

test("the bytes corpus: a read whose bytes count is never touched", () => {
  for (const line of BYTES_CORPUS) {
    expect(readsBytes(line)).toBe(true);
    for (const stdout of [STATUS, "x\n".repeat(50)]) {
      const r = bash(stdout);
      expect(filterResult(line, r)).toBe(r);
    }
  }
  for (const name of ["cat", "head", "tail", "sed", "diff"])
    expect(BYTE_READS.has(name)).toBe(true);
});

test("the filter's conditions: string stdout, success, plain result, one command", () => {
  const r = bash(STATUS);
  for (const extra of [
    { persistedOutputPath: "/tmp/out.txt" },
    { isImage: true },
    { backgroundTaskId: "b1" },
    { structuredContent: {} },
    { interrupted: true },
  ]) {
    const x = bash(STATUS, extra);
    expect(filterResult("git status", x)).toBe(x);
  }
  const err = { isError: true, result: STATUS, text: STATUS };
  expect(filterResult("git status", err)).toBe(err);
  const deny = { deny: "no" };
  expect(filterResult("git status", deny)).toBe(deny);
  const notString = { result: { stdout: 3 } };
  expect(filterResult("git status", notString)).toBe(notString);
  const blocks = { result: [{ type: "text", text: STATUS }] };
  expect(filterResult("git status", blocks)).toBe(blocks);
  // Mixed output: more than one command, a pipe, a redirection
  for (const line of [
    "git status && git log",
    "git status | head",
    "git status > f",
    "git status; ls -l",
  ])
    expect(filterResult(line, r)).toBe(r);
});

test("the filter keys on the result's shape, not on an engine version", () => {
  // A valid Bash shape is compressed whatever the engine says it is
  const r = bash(STATUS);
  const out: any = filterResult("git status", r);
  expect(out).not.toBe(r);
  expect(out.result.stdout).not.toContain("(use ");
  // An unknown shape comes back as the very same object
  for (const x of [
    { result: { output: STATUS } },
    { result: { stdout: ["a"] } },
    { result: STATUS },
    { result: null },
    { result: [{ type: "text", text: STATUS }] },
    {},
  ])
    expect(filterResult("git status", x)).toBe(x);
  expect(filterResult("git status", undefined as any)).toBe(undefined);
});

// ---------------------------------------------------------------------------
// secrets-veil
// ---------------------------------------------------------------------------

const GH = "gh" + "p_" + "A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8";
const AWS = "AK" + "IA" + "ABCDEFGHIJKLMNOP";
const JWT =
  "ey" + "JhbGciOiJIUzI1NiJ9.ey" + "JzdWIiOiIxMjM0NTYifQ.c2lnbmF0dXJlLXZhbHVl";
const PEM =
  "-----BEGIN RSA PRIV" +
  "ATE KEY-----\nMIIEow\nIBAAKC\n-----END RSA PRIV" +
  "ATE KEY-----";
const RANDOM = "q8Zr2Lw9Xv4Tn7Kp3Hs6Jd1Fm5Gb0Yc"; // 32 characters, letters and digits
const ctx = (env: string[] = []) => ({ envValues: env, now: () => Date.now() });

test("veil: an environment credential, every shape, a high-entropy token", () => {
  const envVal = "s3cr3t-" + "value-of-the-env";
  const text = `token: ${envVal}\n${GH}\nkey ${AWS}\n${JWT}\nAuthorization: ${"Bea" + "rer"} abcdefghijklmnop1234\n${PEM}\nhttps:/${"/"}ann:hunter2pass@example.invalid/x\npass${"word"}=correcthorse\nrandom ${RANDOM}\n`;
  const v = veil(text, ctx([envVal]))!;
  const out = String(v.value);
  for (const s of [
    envVal,
    GH,
    AWS,
    JWT,
    "abcdefghijklmnop1234",
    "MIIEow",
    "hunter2pass",
    "correcthorse",
    RANDOM,
  ])
    expect(out).not.toContain(s);
  expect(out).toContain("[masked:");
  expect(v.masked).toBeGreaterThan(8);
});

test("veil: the name of a Go test that passes stays, a pass key's value does not", () => {
  const go =
    "--- PASS: TestStoreGetMissing (0.00s)\n    --- PASS: TestStoreGetMissing/unknown_key (0.00s)\n";
  const kept = veil(go, ctx());
  expect(kept === undefined || kept.masked === 0).toBe(true);
  for (const [i, key] of ["pass: ", "PASS: ", "PASS=", "password=", "--- PASS=", "--- password: "].entries()) {
    const value = "correcthorse" + i;
    expect(String(veil(key + value, ctx())!.value)).not.toContain(value);
  }
});

test("veil: only the whole line of a passing Go test is spared", () => {
  const name = "TestCorrecthorse/battery_staple";
  const read = (s: string) => String(veil(s, ctx())!.value);
  for (const line of [
    `--- PASS: ${name} (0.00s)`,
    `    --- PASS: ${name} (12.34s)\r\nok`,
    `=== RUN   x\n\t--- PASS: ${name} (0.00s)\nPASS`,
  ])
    expect(read(line)).toBe(line);
  for (const line of [
    // in the middle of a line, a second time on the line of a test
    `diagnostic --- PASS: ${name} (0.00s)`,
    `x\n> --- PASS: ${name} (0.00s)`,
    `--- PASS: TestX (0.00s) --- PASS: ${name} (0.00s)`,
    // another case, other blanks, another number of dashes
    `--- pass: ${name} (0.00s)`,
    `--- Pass: ${name} (0.00s)`,
    `--- PASS:  ${name} (0.00s)`,
    `--- PASS:${name} (0.00s)`,
    `---- PASS: ${name} (0.00s)`,
    // no duration right after the name
    `--- PASS: ${name}`,
    `--- PASS: ${name}\n(0.00s)`,
    `--- PASS: ${name} (soon)`,
    `--- PASS: ${name} and more (0.00s)`,
    // the other keys, at the place of PASS
    `--- PASSWORD: ${name} (0.00s)`,
    `--- TOKEN: ${name} (0.00s)`,
    // no name of a Go test
    `--- PASS: correcthorse/battery_staple (0.00s)`,
    `--- PASS: Test-correcthorse (0.00s)`,
  ])
    expect(read(line)).not.toMatch(/correcthorse/i);
});

test("veil: the entropy pass leaves the name of a passing test, and only it", () => {
  // Assembled: a filter on the way would mask the literals.
  const name = ["TestQx7Lm", "Zp2Rv9Kd", "Wc4Hj8Nb", "Fy3Gs6Ta", "Ue5Io1Mq"].join("");
  const secret = ["pQ8vZ3nL", "7kR2wX9m", "B4tY6hJ1", "cF5dG0sA"].join("");
  expect(name.length).toBeGreaterThanOrEqual(40);
  const line = `--- PASS: ${name} (0.00s)`;
  const read = (s: string) => String(veil(s, ctx())!.value);
  expect(read(`    ${line}\nok`)).toBe(`    ${line}\nok`);
  const out = read(`${line} ${secret}`);
  expect(out).toContain(line);
  expect(out).not.toContain(secret);
  for (const other of [name, `x ${line}`, `--- FAIL: ${name} (0.00s)`])
    expect(read(other)).not.toContain(name);
});

test("veil: of a passing test's name, only the first segment is left alone", () => {
  const secret = ["pQ8vZ3nL", "7kR2wX9m", "B4tY6hJ1", "cF5dG0sA"].join("");
  const read = (s: string) => String(veil(s, ctx())!.value);
  for (const kind of ["Test", "Example", "Fuzz", "Benchmark"])
    expect(read(`--- PASS: ${kind}Login/${secret} (0.00s)`)).toBe(
      `--- PASS: ${kind}Login/[masked:entropy] (0.00s)`,
    );
  expect(read(`    --- PASS: TestLogin/${"tok" + "en"}=correcthorse (0.00s)`)).toBe(
    `    --- PASS: TestLogin/${"tok" + "en"}=[masked:assignment] (0.00s)`,
  );
  expect(read(`--- PASS: ${secret} (0.00s)`)).not.toContain(secret);
  const plain = "--- PASS: TestÉtat_2/expired_card/second_try (0.00s)";
  expect(read(plain)).toBe(plain);
});

test("veil: many passing tests are read in a time that follows their number", () => {
  // Long names, one token each: a search of every name for every token takes seconds.
  const line = (i: number) =>
    `--- PASS: TestHandlerRefusesExpiredRequest${i} (0.00s)\n`;
  const text = Array.from({ length: 30_000 }, (_, i) => line(i)).join("");
  const start = performance.now();
  const v = veil(text, ctx())!;
  expect(performance.now() - start).toBeLessThan(1_500);
  expect(v.value).toBe(text);
});

test("veil: a URL's host and path stay, a webhook's secret and a query token do not", () => {
  const url =
    "https://services.example.org/data/downloads/archive/v2/DATASET_V2.7z";
  const avatar = "https://avatars.example.com/u/133899878?v=4";
  expect(exempt("//services.example.org/data/v2/DATASET_V2.7z")).toBe("url");
  const kept = veil([url, avatar].join("\n"), ctx());
  expect(kept === undefined || kept.masked === 0).toBe(true);
  const hook =
    "https://hooks.slack.com/services/test/fixture/not-a-real-secret";
  const query = "https://example.com/dl?token=fixture-not-a-real-token-value";
  const out = String(veil([hook, query].join("\n"), ctx())!.value);
  expect(out).not.toContain("not-a-real-secret");
  expect(out).not.toContain("fixture-not-a-real-token-value");
  expect(out).toContain("[masked:webhook]");
});

test("veil: a webhook host in any case and Discord's versioned route are masked", () => {
  const upper = "https://HOOKS.SLACK.COM/services/test/fixture/not-a-real-secret-upper";
  const discord = "https://discord.com/api/v10/webhooks/000000/not-a-real-secret-discord";
  const out = String(veil([upper, discord].join("\n"), ctx())!.value);
  expect(out).not.toContain("not-a-real-secret-upper");
  expect(out).not.toContain("not-a-real-secret-discord");
  expect(out.match(/\[masked:webhook\]/g)?.length).toBe(2);
});

test("veil: false positives stay (git hash, sha256, UUID, path, integrity, base64 of text)", () => {
  const sha1 = "8e70f9611b4c3d760d5c6c959630ac99069dd078";
  const sha256 =
    "a1133bc924beb6b2b055830ae7847671969a6252f5f341b15aa7491b292fe0ee";
  const uuid = "188cde69-56f4-4dc1-b030-0119217a6d78";
  const path = "plugins/kodflow-hooks/hooks/mod/register.ts";
  const integrity =
    "sha512-Q0NqZ2l3c2VjcmV0aGFzaGJhc2U2NHBhZGRpbmc0NTY3ODkwYWJj";
  const b64text = btoa(
    "The quick brown fox jumps over the lazy dog 1234567890",
  );
  const words = "ProcessRunResultIsStdoutTruncated";
  const text = [sha1, sha256, uuid, path, integrity, b64text, words].join("\n");
  const v = veil(text, ctx())!;
  expect(v.masked).toBe(0);
  expect(exempt(sha1)).toBe("hex");
  expect(exempt(uuid)).toBe("uuid");
  expect(exempt(b64text)).toBe("base64 text");
  expect(entropy("aaaa")).toBe(0);
});

test("veil: a Bash result keeps its shape; an errored one is withheld masked; nothing found is r itself", () => {
  const r = bash(`deploying with ${GH}\n`);
  const out: any = veilResult(r, ctx());
  expect(out.result.stdout).not.toContain(GH);
  expect(Object.keys(out.result).sort()).toEqual(Object.keys(r.result).sort());
  expect(out.ref).toBe(7);
  const clean = bash("nothing here\n");
  expect(veilResult(clean, ctx())).toBe(clean);
  const err = {
    isError: true,
    result: `Exit code 1\n${GH}`,
    text: `Exit code 1\n${GH}`,
  };
  const d: any = veilResult(err, ctx());
  expect(d.deny).toContain("Exit code 1");
  expect(d.deny).not.toContain(GH);
  const blocks = { result: [{ type: "text", text: `x ${AWS}` }] };
  expect(JSON.stringify(veilResult(blocks, ctx()))).not.toContain(AWS);
});

// A picture's base64: long, mixed, high entropy, so the entropy rule takes it
// for a secret when it is read as text
function pixels(n: number): string {
  const abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  let x = 12345;
  let out = "";
  for (let i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
    out += abc[(x >> 16) % 64];
  }
  return out;
}

test("veil: an image block crosses whole, the text beside it is still masked", () => {
  const data = pixels(400);
  // The control: read as text, this very string is masked
  expect(veil(data, ctx())!.masked).toBeGreaterThan(0);
  const image = { type: "image", data, mimeType: "image/png" };
  const nested = {
    type: "image",
    source: { type: "base64", media_type: "image/png", data },
  };
  const only = { result: [image, nested] };
  expect(veilResult(only, ctx())).toBe(only);
  const mixed = {
    result: {
      content: [
        { type: "text", text: `token ${GH}` },
        image,
        nested,
        { type: "text", text: `key ${AWS}` },
      ],
    },
  };
  const out: any = veilResult(mixed, ctx());
  expect(out).not.toBe(mixed);
  expect(out.result.content[1]).toEqual(image);
  expect(out.result.content[2]).toEqual(nested);
  expect(out.result.content[0].text).not.toContain(GH);
  expect(out.result.content[3].text).not.toContain(AWS);
  expect(out.result.content[0].text).toContain("[masked:");
  // Only a block that says it is an image is spared: the same data in a
  // text block is masked
  const text = { result: [{ type: "text", text: data }] };
  expect(JSON.stringify(veilResult(text, ctx()))).not.toContain(data);
});

test("veil: past the size budget the result comes back as it was (fail open)", () => {
  const big = bash(`${GH}\n${"x".repeat(2_000_001)}`);
  expect(veilResult(big, ctx())).toBe(big);
  let t = 0;
  const slow = { envValues: [], now: () => (t += 1000) };
  const r = bash(`${GH}\n`);
  expect(veilResult(r, slow)).toBe(r);
});

// ---------------------------------------------------------------------------
// reader details
// ---------------------------------------------------------------------------

test("reader: argv past wrappers, ANSI-C strings, the forced-push fix", () => {
  expect(
    argvOf(parse("sudo -u root env A=1 git status").commands[0]!).argv,
  ).toEqual(["git", "status"]);
  expect(
    argvOf(parse("GH_REPO=o/r gh pr merge 1").commands[0]!).assigns,
  ).toEqual({ GH_REPO: "o/r" });
  expect(ansiC("\\x67it")).toBe("git");
  expect(withLease("git push -f origin feat")).toBe(
    "git push --force-with-lease origin feat",
  );
});

// ---------------------------------------------------------------------------
// Invariants over the whole module (the source scans are in invariants.ts,
// under node: a plugin test reads no file)
// ---------------------------------------------------------------------------

test("invariant: whatever the policies, the pipeline answers r, a filtered r with the same keys, or { deny }", async () => {
  const lines = ["git status", "gh pr merge 1", "rm -rf x", "ls -la", "cat a"];
  for (const line of lines)
    for (const fail of ["guards", "filter", "none"]) {
      const { p } = policies({
        [fail]: fail === "none" ? undefined : boom,
        filter:
          fail === "filter"
            ? boom
            : async (r: any) => filterResult(line, r),
      } as any);
      const r = bash(STATUS);
      const out: any = await runBash(async () => r, p);
      const ok =
        out === r ||
        (typeof out.deny === "string" && Object.keys(out).length === 1) ||
        (JSON.stringify(Object.keys(out).sort()) ===
          JSON.stringify(Object.keys(r).sort()) &&
          JSON.stringify(Object.keys(out.result).sort()) ===
            JSON.stringify(Object.keys(r.result).sort()));
      expect(ok).toBe(true);
      expect("allow" in out && out.allow === true).toBe(false);
    }
});
