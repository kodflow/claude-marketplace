// run-node.ts — what `claude plugin test` cannot reach: a real file system,
// real `mkdir`/`mv`, and several processes writing one tasks.json at once.
//
//   node run-node.ts            the conformance corpus, the store on disk,
//                               the Go-project rule on disk, then the
//                               bash-guard corpus against the mod's guards
//   node run-node.ts --worker DIR N WAIT_MS   (internal) N task_create in
//                               DIR, each waiting up to WAIT_MS for the lock
//
// Node 22.18 or later runs the TypeScript as it is (type stripping).
import { execFile, spawn } from "node:child_process";
import {
  existsSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  writeFileSync,
  mkdirSync,
  utimesSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname, delimiter } from "node:path";
import { promisify } from "node:util";
import { fileURLToPath } from "node:url";
import { call, conformance } from "./conformance.ts";
import { lock, mutate, unlock, type Port } from "../../hooks/mod/store.ts";
import { MAIN, closed, idle, plan } from "../../hooks/mod/tasks.ts";
import { docsTool, isReadTool, parseReadList } from "../../hooks/mod/calls.ts";
import { docsArgv } from "../../hooks/mod/docs.ts";
import { EPIC_PREDICATES_JSON } from "./epic-predicates.ts";
import { goModuleOf } from "../../hooks/mod/lint.ts";
import { decide, replay, type Row } from "./corpus.ts";
import { forgeMcpJson } from "../../hooks/mod/guards.ts";
import { loadRules } from "../../hooks/mod/patterns.ts";
import { invariants } from "./invariants.ts";
import { bashCandidates, hostArgv, isAbsolutePath } from "../../hooks/mod/host.ts";
import { appendArgv, shapeLine, shapeOf } from "../../hooks/mod/mcp-probe.ts";
import { judgeSpawn, judgeSwitch, parseGated, type SpawnPort } from "../../hooks/mod/fable.ts";
import {
  journalArgv,
  journalFile,
  journalText,
  judgeWorkflowScript,
  parseTable,
  resolveMode,
  definitionPins,
  type JournalLine,
} from "../../hooks/mod/tier.ts";
import { TIER_VECTORS_JSONL } from "./tier-vectors.ts";
import {
  claim,
  closingOf,
  closingOfEpic,
  note,
  worktreePaths,
} from "../../hooks/mod/cleanup.ts";

const run = promisify(execFile);
const HERE = fileURLToPath(import.meta.url);

// Windows: the store's mkdir, ln, mv and rm, and the probe's and the
// journal's sh, run through Git Bash by path, as register.ts runs them
// (host.ts). Undefined elsewhere: argv as it is.
const WIN = process.platform === "win32";
const BASH = bashCandidates({ ...process.env, OS: WIN ? "Windows_NT" : undefined }).find((c) =>
  existsSync(c),
) ?? (WIN ? "bash" : undefined);
const hostRun = (argv: readonly string[]) => hostArgv(argv, BASH);
// NTFS has no POSIX mode bits: node reports 0666 whatever chmod did
const MODES = !WIN;

const disk: Port = {
  read: async (p) => {
    try {
      return readFileSync(p, "utf8");
    } catch {
      return undefined;
    }
  },
  write: async (p, text) => {
    mkdirSync(dirname(p), { recursive: true });
    writeFileSync(p, text);
  },
  run: async (argv) => {
    try {
      const [cmd, ...args] = hostRun(argv);
      const { stdout, stderr } = await run(cmd!, args);
      return { exitCode: 0, stdout, stderr };
    } catch (err: any) {
      return {
        exitCode: typeof err.code === "number" ? err.code : 1,
        stdout: err.stdout ?? "",
        stderr: err.stderr ?? "",
      };
    }
  },
  mtime: async (p) => {
    try {
      return statSync(p).mtimeMs;
    } catch {
      return undefined;
    }
  },
  sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
  now: () => Date.now(),
};

async function create(
  dir: string,
  subject: string,
  waitMs?: number,
): Promise<string> {
  const step = plan("task_create", "main", { subject, epic: 0 });
  return mutate(
    disk,
    dir,
    (data) =>
      step.run(data, { now: Math.floor(Date.now() / 1000), workers: [] }),
    waitMs,
  );
}

if (process.argv[2] === "--worker") {
  const dir = process.argv[3]!;
  const n = Number(process.argv[4]);
  const waitMs = process.argv[5] ? Number(process.argv[5]) : undefined;
  // Unawaited on purpose: the in-process queue must serialise them
  await Promise.all(
    Array.from({ length: n }, (_, i) =>
      create(dir, `p${process.pid} t${i}`, waitMs),
    ),
  );
  process.exit(0);
}

let failed = 0;
const check = (ok: boolean, what: string, detail = "") => {
  if (ok) console.log(`  ok   ${what}`);
  else {
    failed++;
    console.log(`  FAIL ${what}${detail ? `\n       ${detail}` : ""}`);
  }
};

console.log("== conformance corpus (recorded from tasks.py, then the user's tasks)");
const c = conformance();
check(
  c.failures.length === 0,
  `${c.calls} calls answered and written as tasks.py did`,
  c.failures.slice(0, 5).join("\n       "),
);

console.log("== a title over 30 characters is cut, not refused");
{
  const full = "Check the marketplace canary golden";
  const got = call(undefined, "task_create", MAIN, { subject: full, epic: 0, description: "On the tree." }, 1, []);
  const task = got.file === undefined ? undefined : JSON.parse(got.file).tasks[0];
  check(!got.answer.error && got.answer.text.includes("the title was cut"), "the answer says so", got.answer.text);
  check(task?.subject === "Check the marketplace canary", "cut at the last whole word", task?.subject);
  check(task?.full_subject === full, "the whole title kept apart", task?.full_subject);
  check(task?.description === "On the tree.", "the description as it was given", task?.description);
}

console.log("== store on a real file system");
const root = mkdtempSync(join(tmpdir(), "kf-mod-"));
try {
  const dir = join(root, "kodflow", "sessions", "s1");
  check(
    (await create(dir, "First")) === "Task #1 created: First",
    "a first mutation creates the directory and the file",
  );
  check(
    !readdirSync(dir).some((f) => f.startsWith(".tasks.") || f === ".lock.d"),
    "no temporary file and no lock left behind",
  );
  check(
    readFileSync(join(dir, "tasks.json"), "utf8").startsWith(
      '{\n "version": 2',
    ),
    "the file is written as tasks.py wrote it (indent 1)",
  );

  // A lock left by a killed process is broken once stale, and only then
  mkdirSync(join(dir, ".lock.d"));
  const old = (Date.now() - 60_000) / 1000;
  utimesSync(join(dir, ".lock.d"), old, old);
  check(
    (await create(dir, "Second")) === "Task #2 created: Second",
    "a stale lock is broken",
  );
  check(
    !readdirSync(dir).some((f) => f.startsWith(".lock.d")),
    "the broken lock is gone",
  );
  mkdirSync(join(dir, ".lock.d"));
  const t0 = Date.now();
  check(!(await lock(disk, join(dir, ".lock.d"))), "a live lock is not taken");
  check(
    Date.now() - t0 >= 1900,
    "the wait lasts the whole budget before writing through",
  );
  rmSync(join(dir, ".lock.d"), { recursive: true });

  // uutils' mkdir (Ubuntu 26.04) answers 0 to the caller that lost the race
  // for a directory; this one says so of every directory already there
  const racing: Port = {
    ...disk,
    run: async (argv) => {
      const r = await disk.run(argv);
      return argv[0] === "mkdir" && existsSync(argv[1]!)
        ? { ...r, exitCode: 0 }
        : r;
    },
  };
  const held = join(dir, ".lock.d");
  check(await lock(disk, held), "a free lock is taken");
  check(
    !(await lock(racing, held, 200)),
    "a held lock is not taken by a mkdir that lies about the race",
  );
  await unlock(disk, held);
  check(!existsSync(held), "released, the lock directory is gone");

  // A refusal writes nothing
  const before = readFileSync(join(dir, "tasks.json"), "utf8");
  const step = plan("task_create", "main", { subject: "x" });
  let refused = "";
  await mutate(disk, dir, (data) =>
    step.run(data, { now: 1, workers: [] }),
  ).catch((e) => (refused = e.message));
  check(
    refused.startsWith("epic is required") &&
      readFileSync(join(dir, "tasks.json"), "utf8") === before,
    "a refusal leaves the file as it was",
  );

  console.log("== several processes, one tasks.json");
  const shared = join(root, "kodflow", "sessions", "race");
  const PROCS = 6;
  const EACH = 8;
  // What is held here is mutual exclusion, so no writer may write through.
  // With the hooks' 2 s budget it could: 48 turns of a lock taken by
  // polling, each spending four process spawns, overrun 2 s for some waiter
  // on a loaded runner, and the fail-open write (tested above) then lost a
  // task. The budget is therefore one no run of this test reaches.
  const NEVER_MS = 600_000;
  await Promise.all(
    Array.from({ length: PROCS }, () =>
      run(process.execPath, [
        HERE,
        "--worker",
        shared,
        String(EACH),
        String(NEVER_MS),
      ]),
    ),
  );
  const data = JSON.parse(readFileSync(join(shared, "tasks.json"), "utf8"));
  const ids = data.tasks
    .map((t: any) => Number(t.id))
    .sort((a: number, b: number) => a - b);
  check(
    data.tasks.length === PROCS * EACH,
    `${PROCS} processes x ${EACH} calls: every task kept`,
    `${data.tasks.length} tasks`,
  );
  check(
    ids.every((id: number, i: number) => id === i + 1) &&
      data.next_id === PROCS * EACH + 1,
    "ids unique, consecutive, never reused",
  );
  check(
    !readdirSync(shared).some((f) => f !== "tasks.json"),
    "nothing left beside tasks.json",
  );
} finally {
  rmSync(root, { recursive: true, force: true });
}

console.log("== the Go-project rule, on the fixtures lib/gomod.sh is held to");
const fx = JSON.parse(
  readFileSync(join(dirname(HERE), "..", "fixtures", "gomod.json"), "utf8"),
);
const tree = mkdtempSync(join(tmpdir(), "kf-gomod-"));
try {
  for (const f of fx.tree as string[]) {
    mkdirSync(dirname(join(tree, f)), { recursive: true });
    writeFileSync(join(tree, f), "");
  }
  for (const c of fx.cases as any[]) {
    const got = await goModuleOf(
      join(tree, c.file),
      join(tree, c.root),
      async (p) => existsSync(p),
      c.dir === true,
    );
    const rel = got === undefined ? null : got.slice(tree.length + 1);
    check(rel === c.module, c.name, `want ${c.module}, got ${rel}`);
  }
} finally {
  rmSync(tree, { recursive: true, force: true });
}

console.log("== bash-guard corpus, the mod's guards (a real git repository)");
// The same stage as scripts/tests/test_hooks.sh: a repository on feat/test,
// KODFLOW_ROOT off but for the rows marked root.
const lab = mkdtempSync(join(tmpdir(), "kf-guard-"));
try {
  const repo = join(lab, "repo");
  mkdirSync(repo);
  await run("git", ["-C", repo, "init", "-q", "-b", "feat/test"]);
  await run("git", ["-C", repo, "-c", "user.email=t@example.invalid", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "chore: seed"]);
  const corpus = readFileSync(
    join(dirname(HERE), "..", "fixtures", "bash-guard.jsonl"),
    "utf8",
  );
  // The files the plugin ships, read as register.ts reads them
  const rules = await loadRules(
    async (p) => readFileSync(p, "utf8"),
    join(dirname(HERE), "..", "..", "hooks", "patterns"),
  );
  check(rules !== undefined, "hooks/patterns read and parsed", "");
  const base: Parameters<typeof replay>[1] = {
    projectDir: repo,
    home: join(lab, "home"),
    configDir: join(lab, "home", ".claude"),
    read: async (p) => {
      try {
        return readFileSync(isAbsolutePath(p) ? p : join(repo, p), "utf8");
      } catch {
        return undefined;
      }
    },
    git: async (dir, args) => {
      try {
        return (await run("git", ["-C", dir, ...args])).stdout;
      } catch {
        return undefined;
      }
    },
    patterns: async () => rules,
  };
  const r = await replay(corpus, base);
  for (const g of r.gaps) console.log(`  gap  ${g}`);
  check(
    r.failures.length === 0 && r.rows > 200,
    `${r.rows} Bash rows decided as on-tool.sh decides them (${r.passed} passed, ${r.gaps.length} known gaps, ${r.otherTools} rows of other tools left to the shell)`,
    r.failures.slice(0, 10).join("\n       "),
  );

  console.log("== rebase and cherry-pick scan what they replay, the mod's guards");
  // test_hooks.sh's case: a clean branch over an attributed history.
  {
    const rb = join(lab, "rb");
    const id = ["-c", "user.email=t@example.invalid", "-c", "user.name=t"];
    const ai = ["Co-Authored", "-By: Cla", "ude <x@y>"].join("");
    const g = (...a: string[]) => run("git", ["-C", rb, ...id, ...a]);
    mkdirSync(rb);
    await g("init", "-q", "-b", "main");
    await g("commit", "-q", "--allow-empty", "-m", "chore: seed");
    await g("switch", "-q", "-c", "old");
    await g("commit", "-q", "--allow-empty", "-m", "feat: old", "-m", ai);
    await g("switch", "-q", "-c", "clean");
    await g("commit", "-q", "--allow-empty", "-m", "feat: clean");
    // One shell word: forward slashes (git takes either separator), then
    // single-quoted so a space in the lab path stays part of the -C argument.
    const rp = `'${rb.replace(/\\/g, "/").replace(/'/g, "'\\''")}'`;
    // A merge commit is written by rebase -r only: the default rebase drops it.
    await g("switch", "-q", "-c", "side", "main");
    await g("commit", "-q", "--allow-empty", "-m", "feat: side");
    await g("switch", "-q", "-c", "mrg", "main");
    await g("commit", "-q", "--allow-empty", "-m", "feat: mrg");
    await g("merge", "-q", "--no-ff", "-m", "merge: side", "-m", ai, "side");
    await g("switch", "-q", "clean");
    const rows = [
      [`git -C ${rp} rebase old`, 0],
      [`git -C ${rp} rebase --abort`, 0],
      [`git -C ${rp} rebase main`, 2],
      [`git -C ${rp} cherry-pick old`, 2],
      [`git -C ${rp} cherry-pick main`, 0],
      [`git -C ${rp} cherry-pick clean`, 0],
      [`git -C ${rp} cherry-pick main..old`, 2],
      [`git -C ${rp} cherry-pick -x old`, 2],
      [`git -C ${rp} rebase -m main clean`, 2],
      [`git -C ${rp} cherry-pick --stdin <<< old`, 2],
      [`git -C ${rp} rebase main mrg`, 0],
      [`git -C ${rp} rebase -r main mrg`, 2],
      [`git -C ${rp} rebase -C 3 main mrg`, 0],
    ] as const;
    const mini = rows
      .map(([cmd, rc]) =>
        JSON.stringify(
          rc === 2
            ? { family: "replay", cmd, rc, motif: "attribution" }
            : { family: "replay", cmd, rc },
        ),
      )
      .join("\n");
    const m = await replay(mini, base);
    await g("config", "rebase.rebaseMerges", "true");
    const cfg = await replay(
      [
        { family: "replay", cmd: `git -C ${rp} rebase main mrg`, rc: 2, motif: "attribution" },
        { family: "replay", cmd: `git -C ${rp} rebase --no-rebase-merges main mrg`, rc: 0 },
        { family: "replay", cmd: `git -C ${rp} -c rebase.rebaseMerges=false rebase main mrg`, rc: 0 },
        { family: "replay", cmd: `git -C ${rp} -c rebase.rebaseMerges=false rebase -r main mrg`, rc: 2, motif: "attribution" },
      ]
        .map((r) => JSON.stringify(r))
        .join("\n"),
      base,
    );
    await g("config", "--unset", "rebase.rebaseMerges");
    // --config-env: forwarded; a variable not set does not stop the lookup.
    process.env.RM_ENV = "true";
    await g("config", "rebase.rebaseMerges", "true");
    const env = await replay(
      [
        { family: "replay", cmd: `git -C ${rp} --config-env=core.pager=QB_NO_SUCH_VAR rebase main mrg`, rc: 2, motif: "attribution" },
      ]
        .map((r) => JSON.stringify(r))
        .join("\n"),
      base,
    );
    await g("config", "--unset", "rebase.rebaseMerges");
    const env2 = await replay(
      JSON.stringify({ family: "replay", cmd: `git -C ${rp} --config-env=rebase.rebaseMerges=RM_ENV rebase main mrg`, rc: 2, motif: "attribution" }),
      base,
    );
    delete process.env.RM_ENV;
    check(
      env.failures.length === 0 && env2.failures.length === 0 && env.rows + env2.rows === 2,
      "--config-env is forwarded to git config, and a missing variable does not stop the lookup",
      [...env.failures, ...env2.failures].join("\n       "),
    );
    const incf = join(lab, "rm.cfg");
    writeFileSync(incf, "[rebase]\n\trebaseMerges = true\n");
    const inc = `'${incf.replace(/\\/g, "/").replace(/'/g, "'\\''")}'`;
    const ovr = await replay(
      [
        { family: "replay", cmd: `git -C ${rp} -c rebase.rebaseMerges=true rebase main mrg`, rc: 2, motif: "attribution" },
        { family: "replay", cmd: `git -C ${rp} -c rebase.rebaseMerges rebase main mrg`, rc: 2, motif: "attribution" },
        { family: "replay", cmd: `git -C ${rp} -c rebase.rebaseMerges=false -c include.path=${inc} rebase main mrg`, rc: 2, motif: "attribution" },
      ]
        .map((r) => JSON.stringify(r))
        .join("\n"),
      base,
    );
    check(
      cfg.failures.length === 0 && cfg.rows === 4 && ovr.failures.length === 0 && ovr.rows === 3,
      "rebase.rebaseMerges (git -c first, then stored) rewrites merges; -r and --no-rebase-merges win",
      [...cfg.failures, ...ovr.failures].join("\n       "),
    );
    check(
      m.failures.length === 0 && m.rows === rows.length,
      `${m.rows} rebase / cherry-pick rows decided on the replayed commits`,
      m.failures.join("\n       "),
    );
    // An interactive edit stop: --continue reads HEAD's message once the
    // commit is written, not the stale rebase-merge/message.
    const ed = join(lab, "seqed");
    writeFileSync(ed, '#!/bin/sh\nsed "1s/^pick/edit/" "$1" > "$1.t" && mv "$1.t" "$1"\n', { mode: 0o755 });
    await g("switch", "-q", "-c", "edit", "old");
    await g("-c", `sequence.editor='${ed.replace(/\\/g, "/")}'`, "rebase", "-q", "-i", "main").catch(() => {});
    const cont = `git -C ${rp} rebase --continue`;
    const stop1 = await replay(
      JSON.stringify({ family: "replay", cmd: cont, rc: 2, motif: "attribution" }),
      base,
    );
    await g("commit", "-q", "--amend", "--allow-empty", "-m", "feat: old, clean");
    const stop2 = await replay(JSON.stringify({ family: "replay", cmd: cont, rc: 0 }), base);
    await g("rebase", "--continue").catch(() => {});
    check(
      stop1.failures.length === 0 && stop2.failures.length === 0 && stop1.rows + stop2.rows === 2,
      "an edit stop is scanned on HEAD's message: blocked attributed, allowed once amended clean",
      [...stop1.failures, ...stop2.failures].join("\n       "),
    );
    // --skip goes on with the picks left in the todo list.
    {
      const sk = join(lab, "sk");
      const k = (...a: string[]) => run("git", ["-C", sk, ...id, ...a]);
      const put = (f: string, t: string) => writeFileSync(join(sk, f), t);
      mkdirSync(sk);
      await k("init", "-q", "-b", "main");
      put("f", "a\n");
      await k("add", "f");
      await k("commit", "-q", "-m", "chore: seed");
      await k("switch", "-q", "-c", "t");
      put("f", "b\n");
      await k("commit", "-q", "-am", "feat: c1");
      put("g", "g\n");
      await k("add", "g");
      await k("commit", "-q", "-m", "feat: c2", "-m", ai);
      await k("switch", "-q", "-c", "u", "main");
      put("f", "b\n");
      await k("commit", "-q", "-am", "feat: u1", "-m", ai);
      put("h", "h\n");
      await k("add", "h");
      await k("commit", "-q", "-m", "feat: u2");
      await k("switch", "-q", "main");
      put("f", "X\n");
      await k("commit", "-q", "-am", "feat: other");
      const sp = `'${sk.replace(/\\/g, "/").replace(/'/g, "'\\''")}'`;
      const one = (cmd: string, rc: number) =>
        replay(JSON.stringify(rc === 2 ? { family: "replay", cmd, rc, motif: "attribution" } : { family: "replay", cmd, rc }), base);
      const res: Awaited<ReturnType<typeof replay>>[] = [];
      await k("switch", "-q", "t");
      await k("rebase", "-q", "main").catch(() => {});
      res.push(await one(`git -C ${sp} rebase --skip`, 2));
      await k("rebase", "--abort").catch(() => {});
      await k("switch", "-q", "u");
      await k("rebase", "-q", "main").catch(() => {});
      res.push(await one(`git -C ${sp} rebase --skip`, 0));
      await k("rebase", "--abort").catch(() => {});
      await k("switch", "-q", "main");
      await k("cherry-pick", "t~1", "t").catch(() => {});
      res.push(await one(`git -C ${sp} cherry-pick --skip`, 2));
      await k("cherry-pick", "--abort").catch(() => {});
      await k("cherry-pick", "u~1", "u").catch(() => {});
      res.push(await one(`git -C ${sp} cherry-pick --skip`, 0));
      await k("cherry-pick", "--abort").catch(() => {});
      // The apply backend keeps patches under rebase-apply/: --skip scans next+1..last.
      await k("switch", "-q", "t");
      await k("rebase", "-q", "--apply", "main").catch(() => {});
      res.push(await one(`git -C ${sp} rebase --skip`, 2));
      await k("rebase", "--abort").catch(() => {});
      await k("switch", "-q", "u");
      await k("rebase", "-q", "--apply", "main").catch(() => {});
      res.push(await one(`git -C ${sp} rebase --skip`, 0));
      await k("rebase", "--abort").catch(() => {});
      // The cap of 50 comes after the skipped entry is dropped: the 51st is scanned.
      await k("switch", "-q", "-c", "big", (await k("rev-list", "--max-parents=0", "main")).stdout.trim());
      put("f", "b\n");
      await k("commit", "-q", "-am", "feat: b1");
      for (let i = 2; i <= 50; i++) {
        put(`n${i}`, `${i}\n`);
        await k("add", `n${i}`);
        await k("commit", "-q", "-m", `feat: b${i}`);
      }
      put("n51", "z\n");
      await k("add", "n51");
      await k("commit", "-q", "-m", "feat: b51", "-m", ai);
      await k("switch", "-q", "main");
      await k("cherry-pick", "big~50^..big").catch(() => {});
      res.push(await one(`git -C ${sp} cherry-pick --skip`, 2));
      await k("cherry-pick", "--abort").catch(() => {});
      check(
        res.every((r) => r.failures.length === 0 && r.rows === 1),
        "--skip scans the picks left in the todo, not the commit skipped",
        res.flatMap((r) => r.failures).join("\n       "),
      );
    }
  }

  console.log("== mcp.json is never committed, the mod's guards");
  // The corpus' forge rows, then what reads the index (test_hooks.sh too)
  let forgeRows = 0;
  for (const line of corpus.split("\n")) {
    if (!line.trim()) continue;
    const row = JSON.parse(line) as Row & { input?: Record<string, unknown> };
    if (row.family !== "mcp-json" || !row.tool) continue;
    forgeRows++;
    const got = await forgeMcpJson(row.tool, row.input ?? {}, base);
    const rc = got ? 2 : 0;
    check(
      rc === row.rc && (!got || got.motif === row.motif),
      `${row.tool} ${JSON.stringify(row.input).slice(0, 70)}`,
      `want rc=${row.rc}, got rc=${rc}`,
    );
  }
  check(forgeRows > 0, `${forgeRows} forge rows of the mcp-json family`, "");
  const g = (...a: string[]) => run("git", ["-C", repo, "-c", "user.email=t@example.invalid", "-c", "user.name=t", ...a]);
  const bash = async (cmd: string) => (await decide({ family: "mcp-json", cmd, rc: 0, agent: true }, base))[1];
  mkdirSync(join(repo, "sub"));
  writeFileSync(join(repo, ".mcp.json"), "{}\n");
  await g("add", "-f", ".mcp.json");
  check((await bash("git commit -m 'feat: x'")) === "mcp-json", "commit with a staged .mcp.json refused", "");
  check(
    (await forgeMcpJson("mcp__GitKraken__git_commit", { directory: ".", message: "feat: x" }, base))?.motif === "mcp-json",
    "GitKraken git_commit with a staged .mcp.json refused",
    "",
  );
  await g("commit", "-q", "-m", "chore: tracked");
  await g("rm", "-q", "--cached", ".mcp.json");
  check((await bash("git commit -m 'chore: drop'")) === "", "commit of the deletion allowed", "");
  await g("commit", "-q", "-m", "chore: drop");
  writeFileSync(join(repo, "sub", "MCP.json"), "{}\n");
  await g("add", "-f", "sub/MCP.json");
  await g("commit", "-q", "-m", "chore: tracked");
  writeFileSync(join(repo, "sub", "MCP.json"), '{"a":1}\n');
  check((await bash("git commit -am 'feat: x'")) === "mcp-json", "commit -am with a modified tracked mcp.json refused", "");
  check((await bash("git commit -m 'feat: x'")) === "", "plain commit leaves the working tree alone", "");
  await g("checkout", "-q", "sub/MCP.json");
  await g("mv", "sub/MCP.json", "sub/servers.json");
  check((await bash("git commit -m 'chore: mv'")) === "", "a rename away from mcp.json allowed", "");
  await g("commit", "-q", "-m", "chore: mv");
  await g("mv", "sub/servers.json", "sub/mcp.json");
  check((await bash("git commit -m 'chore: mv'")) === "mcp-json", "a rename onto mcp.json refused", "");
  await g("mv", "sub/mcp.json", "sub/servers.json");
  // An empty file, not /dev/null: Git for Windows refuses `nul` as one
  writeFileSync(join(repo, "..", "empty-excludes"), "");
  await g("config", "core.excludesFile", join(repo, "..", "empty-excludes"));
  writeFileSync(join(repo, ".mcp.json"), "{}\n");
  check(
    (await forgeMcpJson("mcp__GitKraken__git_add", { directory: "." }, base))?.motif === "mcp-json",
    "GitKraken git_add of every file with an untracked .mcp.json refused",
    "",
  );
  rmSync(join(repo, ".mcp.json"));
  check(
    (await forgeMcpJson("mcp__GitKraken__git_add", { directory: "." }, base)) === undefined,
    "GitKraken git_add of every file without one allowed",
    "",
  );
  check(
    (await forgeMcpJson("mcp__github__get_file_contents", { owner: "o", repo: "r", path: ".mcp.json" }, base)) === undefined,
    "reading an mcp.json on the forge allowed",
    "",
  );
  // pathspecs git resolves itself: `.`, -A, a list in a file
  await g("commit", "-q", "--allow-empty", "-m", "chore: settle");
  writeFileSync(join(repo, ".mcp.json"), "{}\n");
  check((await bash("git add .")) === "mcp-json", "git add . with an untracked .mcp.json refused", "");
  check((await bash("git add -A && git commit -m 'feat: x'")) === "mcp-json", "git add -A then commit on one line refused", "");
  check((await bash("git add -u")) === "", "git add -u leaves untracked files alone", "");
  writeFileSync(join(repo, "list.txt"), ".mcp.json\n");
  check((await bash("git add --pathspec-from-file=list.txt")) === "mcp-json", "git add --pathspec-from-file naming it refused", "");
  rmSync(join(repo, "list.txt"));
  await g("config", "--unset", "core.excludesFile");
  writeFileSync(join(repo, ".git", "info", "exclude"), ".mcp.json\n");
  check((await bash("git add .")) === "", "git add . skips an ignored .mcp.json", "");
  check((await bash("git add -f .")) === "mcp-json", "git add -f . takes an ignored .mcp.json in", "");
  writeFileSync(join(repo, ".git", "info", "exclude"), "");
  rmSync(join(repo, ".mcp.json"));
  writeFileSync(join(repo, "sub", "mcp.json"), "{}\n");
  await g("add", "-f", "sub/mcp.json");
  await g("commit", "-q", "-m", "chore: tracked");
  writeFileSync(join(repo, "sub", "mcp.json"), '{"a":1}\n');
  check((await bash("git commit -m 'feat: x' -- .")) === "mcp-json", "git commit -- . with a modified tracked mcp.json refused", "");
  check((await bash("git commit -m 'feat: x' sub")) === "mcp-json", "git commit <dir> with a modified tracked mcp.json refused", "");
  writeFileSync(join(repo, "a.txt"), "x\n");
  await g("add", "a.txt");
  await g("commit", "-q", "-m", "chore: a");
  check((await bash("git commit -m 'feat: x' -- a.txt")) === "", "git commit -- a.txt allowed", "");
  await g("checkout", "-q", "sub/mcp.json");
  // -C joins onto the cd directory
  const nested = join(repo, "sub", "nested");
  mkdirSync(nested);
  await run("git", ["-C", nested, "init", "-q", "-b", "feat/n"]);
  writeFileSync(join(nested, ".mcp.json"), "{}\n");
  await run("git", ["-C", nested, "add", "-f", ".mcp.json"]);
  check(
    (await bash("cd sub && git -C nested commit -m 'feat: x'")) === "mcp-json",
    "cd sub && git -C nested commit reads sub/nested's index",
    "",
  );
} finally {
  rmSync(lab, { recursive: true, force: true });
}

console.log("== the gated-model rule on the recorded payloads (tests/fixtures)");
{
  const fx = join(dirname(HERE), "..", "fixtures");
  const lines = (f: string) =>
    readFileSync(join(fx, f), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
  const gated = readFileSync(join(dirname(HERE), "..", "..", "hooks", "gated-models.txt"), "utf8");
  // The recorder's own definitions, as they were when the payloads were taken
  const defs: Record<string, string> = {
    "t0rec:rec-frontmatter": "---\nname: rec-frontmatter\nmodel: haiku\neffort: low\n---\n",
    "t0rec:rec-inherit": "---\nname: rec-inherit\nmodel: inherit\n---\n",
    "t0rec:rec-fable": "---\nname: rec-fable\nmodel: fable\neffort: low\n---\n",
  };
  const port = (over: Partial<SpawnPort> = {}): SpawnPort => ({
    gated: async () => gated,
    mode: async () => "on",
    definition: async (t) => defs[t],
    envModel: async () => undefined,
    envForce: async () => false,
    granted: async () => false,
    grant: async () => undefined,
    present: () => false,
    ask: async () => "Refuse",
    ...over,
  });
  // What each recorded spawn must come to, nobody at the prompt, no grant
  const want: Record<string, string> = {
    "plugin agent, frontmatter model, no per-call model": "pass",
    "model: inherit agent, per-call model haiku": "pass",
    "built-in Explore from the main thread": "pass",
    "built-in Explore from inside a subagent (parentAgentId)": "pass",
    "general-purpose, per-call model haiku": "pass",
    "plugin agent pinned to fable in its frontmatter": "refuse",
    "per-call model fable": "refuse",
    "workflow inner agent": "pass",
  };
  const spawns = lines("agent-spawn.jsonl").filter((r) => r.input);
  check(spawns.length === Object.keys(want).length, "every recorded spawn shape is judged", String(spawns.length));
  for (const r of spawns) {
    const e = r.input;
    check(
      typeof e.subagentType === "string" && typeof e.parentModel === "string" && typeof e.fork === "boolean"
        && (e.model === undefined || typeof e.model === "string"),
      `recorded shape holds the keys the rule reads: ${r.case}`,
      JSON.stringify(Object.keys(e)),
    );
    const v = await judgeSpawn(e, port());
    check(v.kind === want[r.case], `${r.case}: ${want[r.case]}`, `${v.kind} (${v.why})`);
    if (want[r.case] === "refuse") {
      const g = await judgeSpawn(e, port({ granted: async () => true }));
      check(g.kind === "pass" && /session grant/.test(g.why), `${r.case}: passes once the session is granted`, g.why);
    }
  }
  const sw = lines("agent-mod-events.jsonl").find((r) => r.case === "classic.PreModelSwitch input (mod)")!.input;
  check(sw.source === "command", "a typed /model is recorded as source command", sw.source);
  check(
    judgeSwitch({ ...sw, to_model: "claude-fable-5-1", requested_model: "fable" }, parseGated(gated), "on").kind === "grant",
    "the recorded /model shape, aimed at a gated model, grants the session",
    "",
  );
  check(judgeSwitch(sw, parseGated(gated), "on").kind === "pass", "the recorded /model haiku passes ungated", "");
}

console.log("== cleanup on close: whose worktree, when, and the script it runs");
{
  const H = "/h/x";
  const eq = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);
  check(
    eq(
      worktreePaths(
        "git -C ~/P/repo worktree add ~/P/.worktrees/repo-a -b feat/a origin/main && cd /p/.worktrees/repo-b/src",
        H,
      ),
      [`${H}/P/.worktrees/repo-a`, "/p/.worktrees/repo-b"],
    ),
    "worktree roots read from a command, ~ expanded, sub-paths cut at the root",
  );
  check(
    eq(worktreePaths('{"file_path":"$HOME/.worktrees/r-x/a.ts"}', H), [`${H}/.worktrees/r-x`]),
    "$HOME expanded in a file path",
  );
  check(
    eq(worktreePaths("ls .worktrees/rel && echo /a/.worktrees/ /b/.worktrees/..", H), []),
    "a relative path, a bare .worktrees/ and .. are not worktrees",
  );

  // A task handed to a worker, then completed: the link is dropped by the
  // update, closingOf reads it from the list as it was before
  const W = [{ id: "agent-1", type: "dev", alive: true }];
  let data: any = undefined;
  const apply = (tool: any, agent: string, args: any) => {
    const step = plan(tool, agent, args);
    const d = data ?? JSON.parse(JSON.stringify({ version: 2, next_id: 1, next_epic: 1, epics: [], active: {}, tasks: [] }));
    step.run(d, { now: 1, workers: W });
    data = d;
  };
  apply("task_epic", "main", { title: "Feature" });
  apply("task_create", "main", { subject: "Build it", epic: 1 });
  apply("task_create", "main", { subject: "Review it", epic: 1 });
  apply("task_update", "main", { id: "1", status: "in_progress", worker: "dev" });
  let before = structuredClone(data);
  apply("task_update", "main", { id: "1", status: "completed" });
  check(
    eq(closingOf(before, data, "#1"), { workers: ["agent-1"], epic: 1, epicDone: false }),
    "a completed task names its worker, epic still open",
    JSON.stringify(closingOf(before, data, "#1")),
  );
  before = structuredClone(data);
  apply("task_update", "main", { id: "2", status: "completed" });
  check(
    eq(closingOf(before, data, "2"), { workers: ["agent-1"], epic: 1, epicDone: true }),
    "the last task of an epic ends it, with every worker its tasks ever had",
    JSON.stringify(closingOf(before, data, "2")),
  );
  before = structuredClone(data);
  apply("task_update", "main", { id: "2", status: "completed" });
  check(closingOf(before, data, "2") === undefined, "a task already completed triggers nothing");

  const root = mkdtempSync(join(tmpdir(), "kf-clean-"));
  try {
    const dir = join(root, "s");
    await note(disk, dir, "agent-1", ["/w/.worktrees/r-a"]);
    await note(disk, dir, "agent-1", ["/w/.worktrees/r-a", "/w/.worktrees/r-b"]);
    await note(disk, dir, "agent-2", ["/w/.worktrees/r-c"]);
    await note(disk, dir, "agent-3", ["/w/.worktrees/r-d"]);
    const agents = JSON.stringify({ agents: { "agent-3": { type: "x", epic: 1 } } });
    check(
      eq(await claim(disk, dir, { workers: ["agent-1"], epic: 1, epicDone: false }, agents), [
        "/w/.worktrees/r-a",
        "/w/.worktrees/r-b",
      ]),
      "a task's worker: its worktrees, each once",
    );
    check(
      eq(await claim(disk, dir, { workers: [], epic: 1, epicDone: true }, agents), [
        "/w/.worktrees/r-a",
        "/w/.worktrees/r-b",
        "/w/.worktrees/r-d",
      ]),
      "an epic closed: the workers of its tasks and the subagents started on it, not the others",
    );
    check(
      eq(await claim(disk, dir, { workers: [], epic: 2, epicDone: false }, agents), []),
      "no worker, epic open: nothing",
    );

    // The whole way through: a real repository, a merged PR, the script
    const T = join(root, "git");
    mkdirSync(join(T, "bin"), { recursive: true });
    const git = (...a: string[]) => run("git", a);
    await git("init", "-q", "--bare", "-b", "main", join(T, "remote.git"));
    await git("clone", "-q", join(T, "remote.git"), join(T, "repo"));
    const env = { ...process.env, GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.invalid", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.invalid" };
    const g = (...a: string[]) => run("git", a, { env });
    await g("-C", join(T, "repo"), "commit", "-q", "--allow-empty", "-m", "seed");
    await g("-C", join(T, "repo"), "push", "-q", "origin", "main");
    const wt = join(T, ".worktrees", "repo-z");
    await g("-C", join(T, "repo"), "worktree", "add", "-q", "-b", "feat/z", wt);
    await g("-C", wt, "commit", "-q", "--allow-empty", "-m", "feat: z");
    await g("-C", wt, "push", "-q", "-u", "origin", "feat/z");
    const head = (await g("-C", wt, "rev-parse", "HEAD")).stdout.trim();
    writeFileSync(
      join(T, "bin", "gh"),
      `#!/bin/bash\necho '[{"number":1,"state":"MERGED","headRefOid":"${head}","url":"u"}]'\n`,
      { mode: 0o755 },
    );
    await note(disk, dir, "agent-9", worktreePaths(`cd ${wt} && git commit`, H));
    const paths = await claim(disk, dir, { workers: ["agent-9"], epic: 3, epicDone: false }, undefined);
    const script = join(dirname(HERE), "..", "..", "hooks", "scripts", "cleanup.sh");
    await run(BASH ?? "bash", [script, dir, ...paths], {
      // Windows spells it Path: a second PATH beside it is a coin toss
      env: {
        ...Object.fromEntries(Object.entries(env).filter(([k]) => k.toUpperCase() !== "PATH")),
        PATH: `${join(T, "bin")}${delimiter}${process.env.PATH}`,
      },
    });
    // Read before the traced run, which could remove it and hide this one's failure
    const left = existsSync(wt);
    if (left) {
      // Why it stayed: the script traced, its last lines in the failure
      const traced = await run(BASH ?? "bash", ["-x", script, dir, ...paths], {
        env: { ...Object.fromEntries(Object.entries(env).filter(([k]) => k.toUpperCase() !== "PATH")), PATH: `${join(T, "bin")}${delimiter}${process.env.PATH}` },
      }).catch((e: any) => e);
      console.log(String(traced.stderr ?? "").split("\n").slice(-60).join("\n"));
    }
    const notices = (() => { try { return readFileSync(join(dir, "cleanup-notices"), "utf8"); } catch { return "(no notice)"; } })();
    check(!left, "end to end: the worktree of a merged PR is removed", `paths ${JSON.stringify(paths)}; ${notices.trim()}`);
    const branches = (await g("-C", join(T, "remote.git"), "branch", "--list", "feat/z")).stdout.trim();
    check(branches === "", "end to end: its remote branch is deleted");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

console.log("== the MCP probe's append, on a real file system");
{
  const root = mkdtempSync(join(tmpdir(), "mcp-probe-"));
  const file = join(root, "mcp-shapes.jsonl");
  const append = (text: string) =>
    new Promise<number | null>((resolve) => {
      const [cmd, ...args] = hostRun(appendArgv(file));
      const p = spawn(cmd!, args, { stdio: ["pipe", "ignore", "ignore"] });
      p.on("close", resolve);
      p.stdin.end(text);
    });
  try {
    const line = shapeLine(shapeOf("mcp__s__t", { result: "body-of-the-result" }, Date.now()));
    check((await append(line)) === 0, "a new file is created");
    if (MODES) check((statSync(file).mode & 0o777) === 0o600, "a new file is 0600");
    writeFileSync(file, readFileSync(file, "utf8"), { mode: 0o644 });
    if (MODES) await run("chmod", ["644", file]);
    check((await append(line)) === 0, "a second line is appended");
    if (MODES) check((statSync(file).mode & 0o777) === 0o600, "a file that was 0644 comes out 0600");
    const rows = readFileSync(file, "utf8").split("\n").filter(Boolean);
    check(rows.length === 2 && rows.every((r) => JSON.parse(r).form === "string"), "two lines, each a JSON object");
    check(!readFileSync(file, "utf8").includes("body-of-the-result"), "no value of the result is in the file");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

console.log("== tier: the shared vectors (tests/fixtures/tier-vectors.jsonl)");
{
  const here = dirname(HERE);
  const fixture = readFileSync(join(here, "..", "fixtures", "tier-vectors.jsonl"), "utf8");
  check(fixture === TIER_VECTORS_JSONL, "tier-vectors.ts carries the fixture byte for byte");
  const table = parseTable(readFileSync(join(here, "..", "..", "hooks", "tier-table.tsv"), "utf8"));
  check(table.some((r) => r.kind === "role") && table.some((r) => r.kind === "exempt"), "the tier table has role and exempt rows");
  const rows = fixture.split("\n").filter(Boolean).map((l) => JSON.parse(l));
  let n = 0;
  for (const v of rows) {
    n++;
    if (v.kind === "frontmatter") {
      const got = definitionPins(v.text, v.key);
      check(got === v.pinned, `frontmatter: ${v.name}`, `pinned ${got}, want ${v.pinned}`);
    } else if (v.kind === "mode") {
      const got = resolveMode({ env: v.env ?? undefined, session: v.session ?? undefined, global: v.global ?? undefined, skew: v.skew });
      check(got.mode === v.mode && got.source === v.source, `mode: ${v.name}`, JSON.stringify(got));
    } else {
      const got = await judgeWorkflowScript(v.script, { definition: async () => undefined, table });
      const kind = got.kind === "judged" ? "judged" : got.reason;
      let ok = kind === v.expect;
      if (ok && got.kind === "judged") {
        const missing = got.missing.map((c) => [c.index, c.missing]);
        ok = got.calls.length === v.calls && JSON.stringify(missing) === JSON.stringify(v.missing);
      }
      if (ok && got.kind === "pass" && v.calls !== undefined) ok = got.calls === v.calls;
      check(ok, `script: ${v.name}`, JSON.stringify(got));
    }
  }
  check(n === rows.length && n > 40, `${n} vectors read`);
  // T0 #20: the shape the mod returns on a Workflow call is the recorded accepted one
  const results = readFileSync(join(here, "..", "fixtures", "tier-workflow-results.jsonl"), "utf8")
    .split("\n").filter(Boolean).map((l) => JSON.parse(l));
  const shape = results.find((r) => r.input?.accepted)?.input;
  check(
    Array.isArray(shape?.accepted?.context) && shape.accepted.context.every((c: unknown) => typeof c === "string") &&
      typeof shape?.rejected?.context === "string",
    "the recorded tool.call return: context accepted as an array of strings, rejected as a string",
  );
}

console.log("== tier: the journal is appended, never rewritten");
{
  const root = mkdtempSync(join(tmpdir(), "tier-journal-"));
  const dir = join(root, "kodflow", "sessions", "s1");
  const line = (reason: string): JournalLine => ({
    ts: "2026-11-10T00:00:00Z", source: "mod", mode: "warn", mode_source: "default", would_refuse: false, action: "pass",
    reason, subagent_type: "workflow", caller: "main", has_model: false, has_effort: false,
    pinned_model: "", pinned_effort: "", tool_use_id: "t",
  });
  const append = (text: string) =>
    new Promise<number | null>((resolve) => {
      const [cmd, ...args] = hostRun(journalArgv(dir, journalFile(dir)));
      const p = spawn(cmd!, args, { stdio: ["pipe", "ignore", "ignore"] });
      p.on("close", resolve);
      p.stdin.end(text);
    });
  try {
    check((await append(journalText([line("tier-unjudged")]))) === 0, "the session directory and the file are created");
    writeFileSync(journalFile(dir), readFileSync(journalFile(dir), "utf8") + '{"source":"shell"}\n');
    check((await append(journalText([line("tier"), line("tier-resume")]))) === 0, "a second append succeeds");
    const got = readFileSync(journalFile(dir), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
    check(
      got.map((r) => r.reason ?? r.source).join(",") === "tier-unjudged,shell,tier,tier-resume",
      "the shell's line between the mod's is kept, in order",
    );
    if (MODES) check((statSync(journalFile(dir)).mode & 0o077) === 0, "the journal is private (umask 077)");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

console.log("== epic predicates: the shared fixture (tests/fixtures/epic-predicates.json)");
{
  const here = dirname(HERE);
  const text = readFileSync(join(here, "..", "fixtures", "epic-predicates.json"), "utf8");
  check(text === EPIC_PREDICATES_JSON, "epic-predicates.ts carries the fixture byte for byte");
  const fx = JSON.parse(text);
  check(fx.data.epics.some((e: any) => e.closed_at === Infinity), "1e999 reaches the reader as written (Infinity, open)");
  const ids = (pick: (e: any) => boolean) => JSON.stringify(fx.data.epics.filter(pick).map((e: any) => e.id));
  check(ids((e) => closed(e)) === JSON.stringify(fx.expect.closed), "closed", ids((e) => closed(e)));
  check(
    ids((e) => idle(fx.data, e, fx.now, fx.live)) === JSON.stringify(fx.expect.idle),
    "idle",
    ids((e) => idle(fx.data, e, fx.now, fx.live)),
  );
  // An epic closed by task_focus: its workers handed to the cleanup
  const before = { ...fx.data, epics: [{ id: 1, agent: "main", title: "E" }], tasks: [
    { id: "1", agent: "main", epic: 1, status: "completed", workers: ["w1", "w2"] },
    { id: "2", agent: "main", epic: 1, status: "pending", worker_id: "w3" },
  ] };
  const after = JSON.parse(JSON.stringify(before));
  after.epics[0].closed_at = 5;
  check(
    JSON.stringify(closingOfEpic(before as any, after as any)) === JSON.stringify({ workers: ["w1", "w2", "w3"], epic: 1, epicDone: true }),
    "a closure hands the union of its tasks' workers to the cleanup",
  );
  check(closingOfEpic(after as any, after as any) === undefined, "nothing newly closed, nothing handed");
}

console.log("== triage: the read list (hooks/scripts/lib/read-tools.txt)");
{
  const text = readFileSync(join(dirname(HERE), "..", "..", "hooks", "scripts", "lib", "read-tools.txt"), "utf8");
  const list = parseReadList(text);
  const prefixes = list.filter((l) => l.endsWith("*"));
  check(
    JSON.stringify(prefixes) === JSON.stringify(["mcp__kodflow-hooks__task_*", "mcp__plugin_kodflow-hooks_tasks__task_*"]),
    "the only prefixes are the two task-tool prefixes",
    JSON.stringify(prefixes),
  );
  check(!list.some((l) => /[?[\]]/.test(l) || (l.includes("*") && !l.endsWith("*"))), "no other pattern");
  for (const tool of ["Read", "Glob", "Grep", "LS", "ToolSearch", "AskUserQuestion", "WebFetch", "WebSearch", "mcp__github__get_me",
    "mcp__context7__resolve-library-id", "mcp__context7__query-docs", "ListMcpResourcesTool", "ReadMcpResourceTool", "ReadMcpResourceDirTool", "ListAgents"])
    check(isReadTool(list, tool), `${tool} reads`);
  for (const tool of ["Bash", "Write", "Edit", "MultiEdit", "NotebookEdit", "Agent", "Skill", "mcp__github__mark_all_notifications_read", "mcp__github__create_pull_request", "mcp__x_tasks__task_create"])
    check(!isReadTool(list, tool), `${tool} is not on the read list`);
}

console.log("== docs_search");
{
  const text = readFileSync(join(dirname(HERE), "..", "..", "hooks", "scripts", "lib", "read-tools.txt"), "utf8");
  check(isReadTool(parseReadList(text), "mcp__kodflow-hooks__docs_search"), "docs_search is on the read list");
  check(docsTool("mcp__kodflow-hooks__docs_search") === "docs_search", "docsTool names it");
  check(docsTool("mcp__kodflow-hooks__task_list") === undefined && docsTool("docs_search") === undefined, "docsTool names nothing else");
  const argv = docsArgv("/p/kf_docs.py", { query: "0.2.57", area: "net", all: true, limit: 3, bogus: 1 });
  check(
    JSON.stringify(argv) === JSON.stringify(["python3", "-I", "/p/kf_docs.py", "search", "0.2.57", "--format", "md", "--area", "net", "--all", "--limit", "3"]),
    "docsArgv builds the isolated CLI call",
    JSON.stringify(argv),
  );
  check(docsArgv("/p", { query: "  " }) === undefined && docsArgv("/p", {}) === undefined, "an empty query builds nothing");
  check(!docsArgv("/p", { query: "x", limit: 99 })!.includes("--limit"), "a limit out of range is dropped");
}

console.log("== invariants over the hooks module");
{
  const bad = invariants(join(dirname(HERE), "..", "..", "hooks", "mod"));
  check(
    bad.length === 0,
    "never allow; { result } only from the task tools, the filter and the veil; the probe pure and valueless; the secret variables read are SECRET_VARS",
    bad.join("\n       "),
  );
}

console.log(failed ? `${failed} failure(s)` : "all passed");
process.exit(failed ? 1 : 0);
