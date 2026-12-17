/// <reference path="./node.d.ts" />
// winpipe.spec.ts — the Windows discovery of #143, run on any platform: the
// anchor under %LOCALAPPDATA%, the pipe name the daemon's IPC library
// derives from a socket path and the account's SID, the SID read from
// whoami, the client dialling the pipe, and POSIX left exactly as it was.
// The last two tests run on a Windows host only (ci.yml `parity`); whether
// the engine's `$.http.fetch` takes a pipe name as `socketPath`, and
// ktn-linter's own daemon, are not tested.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { createServer, request, type IncomingMessage, type ServerResponse } from "node:http";
import process from "node:process";
import { Client } from "../../hooks/mod/client.ts";
import { anchorPaths, parseEndpoint } from "../../hooks/mod/endpoint.ts";
import {
  isSid,
  isWindowsAbsolute,
  pipeNameOf,
  sidFromWhoami,
  webDigest,
  windowsAnchors,
  windowsBase,
  windowsNormal,
  whoamiArgv,
} from "../../hooks/mod/winpipe.ts";
import { ANCHOR, HOME, SOCKET, WS, endpointJson, world } from "./harness.ts";

const WSOCK = "C:\\Users\\dev\\AppData\\Local\\ktn-linter\\user.sock";
const WEXE = "C:\\Program Files\\ktn\\ktn-linter.exe";
const LAD = "C:\\Users\\dev\\AppData\\Local";
const WANCHOR = `${LAD}\\ktn-linter\\endpoint.json`;
const SID = "S-1-5-21-1004336348-1177238915-682003330-1001";
const SYSROOT = "C:\\Windows";
const WHOAMI = "C:\\Windows\\System32\\whoami.exe";
const WHOAMI_OUT = `"desktop-7q2\\dev","${SID}"\r\n`;

// The formula of proc/ipc `pipeName(path, sid)` (kitsunium/sdk internal
// v0.30.24, internal/service/proc/ipc/pipe_windows.go:151-153), written out
// with node's own hash: the module under test uses WebCrypto, so the two
// implementations meet here.
const expected = (path: string, sid = SID) =>
  `\\\\.\\pipe\\ipc-${sid}-${createHash("sha256").update(path.toLowerCase()).digest("hex").slice(0, 16)}-${path.slice(path.lastIndexOf("\\") + 1)}`;

test("drive paths are Windows absolute; POSIX, relative, UNC and NUL are not", () => {
  for (const p of [WSOCK, "c:/x", "Z:\\"])
    assert.equal(isWindowsAbsolute(p), true, p);
  for (const p of [
    "/run/x.sock",
    "C:",
    "C:x",
    "\\\\server\\share\\x",
    "x\\y",
    "",
    "C:\\a\0b",
    7,
  ])
    assert.equal(isWindowsAbsolute(p), false, String(p));
});

test("a clean path is kept; separators normalised; dot segments and non-ASCII refused", () => {
  assert.equal(windowsNormal(WSOCK), WSOCK);
  assert.equal(
    windowsNormal("C:/Data//dev\\x.sock\\"),
    "C:\\Data\\dev\\x.sock",
  );
  assert.equal(windowsNormal("C:\\a\\..\\b"), undefined);
  assert.equal(windowsNormal("C:\\a\\.\\b"), undefined);
  assert.equal(windowsNormal("C:\\Users\\dév\\x.sock"), undefined);
  assert.equal(windowsBase(WSOCK), "user.sock");
});

test("the pipe name is proc/ipc's formula: the SID, lower-cased path, eight bytes of hash", async () => {
  // A known vector, fixed by hand so a change of the formula on either side shows
  assert.equal(
    await pipeNameOf(WSOCK, SID),
    `\\\\.\\pipe\\ipc-${SID}-524f7416d28f81b5-user.sock`,
  );
  // Two accounts, one path: two pipes (kitsunium/sdk#1318)
  assert.notEqual(await pipeNameOf(WSOCK, SID), await pipeNameOf(WSOCK, "S-1-5-21-1-2-3-1002"));
  assert.equal(await pipeNameOf(WSOCK, SID), expected(WSOCK));
  // Case folds into the hash, never into the base
  assert.equal(
    await pipeNameOf(WSOCK.toUpperCase(), SID),
    expected(WSOCK).replace("user.sock", "USER.SOCK"),
  );
  assert.equal(
    await pipeNameOf(WSOCK.replaceAll("\\", "/"), SID),
    expected(WSOCK),
  );
});

test("a path that cannot be derived safely, or a digest that fails, gives no pipe", async () => {
  assert.equal(await pipeNameOf("C:\\a\\..\\user.sock", SID), undefined);
  assert.equal(await pipeNameOf("C:\\", SID), undefined);
  assert.equal(await pipeNameOf("/run/user.sock", SID), undefined);
  assert.equal(
    await pipeNameOf(WSOCK, SID, async () => {
      throw new Error("no crypto");
    }),
    undefined,
  );
  assert.equal(
    await pipeNameOf(WSOCK, SID, async () => new Uint8Array(4)),
    undefined,
  );
  for (const bad of ["", "S-1", "s-1-5-21-1", "S-1-5-21-1\nx", "1-5-21", "S-1-5-x"])
    assert.equal(await pipeNameOf(WSOCK, bad), undefined, bad);
  assert.equal((await webDigest(new Uint8Array())).length, 32);
});

test("the Windows anchor comes from a drive-path LOCALAPPDATA only", () => {
  assert.deepEqual(windowsAnchors(LAD), [WANCHOR]);
  assert.deepEqual(windowsAnchors(`${LAD}\\`), [WANCHOR]);
  assert.deepEqual(windowsAnchors("C:\\"), ["C:\\ktn-linter\\endpoint.json"]);
  for (const v of [undefined, "", "/srv/dev", "AppData"])
    assert.deepEqual(windowsAnchors(v), []);
});

test("POSIX unchanged: the HOME anchors alone, in their order, with or without LOCALAPPDATA unset", () => {
  const posix = [
    `${HOME}/.local/state/ktn-linter/endpoint.json`,
    `${HOME}/Library/Application Support/ktn-linter/endpoint.json`,
  ];
  assert.deepEqual(anchorPaths(HOME), posix);
  assert.deepEqual(anchorPaths(HOME, undefined), posix);
  assert.deepEqual(anchorPaths(HOME, "/not/a/drive"), posix);
  assert.deepEqual(anchorPaths(`${HOME}/`), posix);
  assert.deepEqual(anchorPaths(undefined, LAD), [WANCHOR]);
  assert.deepEqual(anchorPaths("C:\\Users\\dev", LAD), [WANCHOR]);
});

test("endpoint.json: a Windows socket and binary are absolute; a relative one is still refused", () => {
  const r = parseEndpoint(endpointJson({ socket: WSOCK, exe: WEXE }), { windows: true });
  assert.equal(r.ok, true);
  if (r.ok)
    assert.deepEqual([r.endpoint.socket, r.endpoint.exe], [WSOCK, WEXE]);
  assert.equal(
    parseEndpoint(endpointJson({ socket: "ktn\\user.sock" }), { windows: true }).ok,
    false,
  );
  const posix = parseEndpoint(endpointJson());
  assert.equal(posix.ok && posix.endpoint.socket, SOCKET);
});

test("the SID is whoami's last CSV field, a SID or nothing", () => {
  assert.equal(isSid(SID), true);
  assert.equal(isSid("S-1-5-18"), true);
  for (const v of [undefined, 7, "", "S-1-", "S-1-5", "S-2-5-18", "S-1-5-18 ", "x S-1-5-18"])
    assert.equal(isSid(v), false, String(v));
  assert.equal(sidFromWhoami(WHOAMI_OUT), SID);
  assert.equal(sidFromWhoami(`"x\\a,\"b","${SID}"`), SID);
  for (const v of [undefined, "", "INFO: no", `"x\\dev"`, `"x\\dev","S-1-x"`, `${SID}`])
    assert.equal(sidFromWhoami(v), undefined, String(v));
});

test("whoami runs by its absolute path under a drive-path SystemRoot, never from PATH", () => {
  assert.deepEqual(whoamiArgv(SYSROOT), [WHOAMI, "/user", "/fo", "csv", "/nh"]);
  assert.deepEqual(whoamiArgv("c:/WINDOWS/"), ["c:\\WINDOWS\\System32\\whoami.exe", "/user", "/fo", "csv", "/nh"]);
  for (const v of [undefined, "", "Windows", "/usr", "C:\\", "C:\\a\\..\\Windows"])
    assert.equal(whoamiArgv(v), undefined, String(v));
});

function windowsWorld(over: Record<string, unknown> = {}) {
  const w = world();
  const pipe = expected(WSOCK);
  w.files.delete(ANCHOR);
  w.files.set(WANCHOR, endpointJson({ socket: WSOCK, exe: WEXE, ...over }));
  const seen: string[] = [];
  const fetch = w.port.fetch;
  w.port.home = async () => undefined;
  w.port.localAppData = async () => LAD;
  w.port.systemRoot = async () => SYSROOT;
  const run = w.port.run!;
  const whoami = { calls: 0, answer: async () => ({ exitCode: 0, stderr: "", stdout: WHOAMI_OUT }) };
  w.port.run = async (argv, init) => {
    if (argv[0] !== WHOAMI) return run(argv, init);
    whoami.calls++;
    assert.deepEqual(argv.slice(1), ["/user", "/fo", "csv", "/nh"]);
    assert.equal(init.cwd, "C:\\");
    return whoami.answer();
  };
  w.port.fetch = (url, init) => {
    seen.push(init.socketPath);
    return fetch(url, {
      ...init,
      socketPath: init.socketPath === pipe ? SOCKET : "wrong",
    });
  };
  return { w, seen, pipe, whoami };
}

test("on Windows the client reads the LOCALAPPDATA anchor and dials this account's pipe, never the path", async () => {
  const { w, seen, pipe, whoami } = windowsWorld();
  const c = new Client(w.port);
  c.setWorkspace(WS);
  await c.refresh();
  assert.equal(w.last().kind, "ready");
  assert.ok(pipe.includes(`\\ipc-${SID}-`), pipe);
  assert.ok(seen.length >= 2);
  assert.ok(
    seen.every((s) => s === pipe),
    seen.join(","),
  );
  // The SID is read once, not on every refresh
  c.handshaken = false;
  await c.refresh({ force: true });
  assert.equal(w.last().kind, "ready");
  assert.equal(whoami.calls, 1);
});

test("on Windows a SID that cannot be read is unreachable, with no request; a forced refresh reads again", async () => {
  for (const answer of [
    async () => ({ exitCode: 1, stderr: "ERROR", stdout: "" }),
    async () => ({ exitCode: 0, stderr: "", stdout: "garbage" }),
    async (): Promise<never> => {
      throw new Error("spawn ENOENT");
    },
  ]) {
    const { w, seen, whoami } = windowsWorld();
    whoami.answer = answer as any;
    const c = new Client(w.port);
    c.setWorkspace(WS);
    await c.refresh();
    assert.equal(w.last().kind, "unreachable");
    assert.match(w.last().detail!, /SID du compte/);
    assert.equal(seen.length, 0);
    // A tick does not spawn whoami again
    await c.refresh();
    assert.equal(whoami.calls, 1);
    // A person's refresh does, and a good answer then dials the pipe
    whoami.answer = async () => ({ exitCode: 0, stderr: "", stdout: WHOAMI_OUT });
    await c.refresh({ force: true });
    assert.equal(whoami.calls, 2);
    assert.equal(w.last().kind, "ready");
  }
});

test("on Windows with no host commands, or no SystemRoot, the SID is unknown and nothing is dialled", async () => {
  {
    const { w, seen } = windowsWorld();
    w.port.run = undefined;
    const c = new Client(w.port);
    c.setWorkspace(WS);
    await c.refresh();
    assert.equal(w.last().kind, "unreachable");
    assert.match(w.last().detail!, /SID du compte/);
    assert.equal(seen.length, 0);
  }
  for (const bad of [async () => undefined, async () => "Windows", () => { throw new Error("env"); }]) {
    const { w, seen, whoami } = windowsWorld();
    (w.port as any).systemRoot = bad;
    const c = new Client(w.port);
    c.setWorkspace(WS);
    await c.refresh();
    assert.equal(w.last().kind, "unreachable");
    assert.equal(whoami.calls, 0);
    assert.equal(seen.length, 0);
  }
});

test("on Windows the launch runs the drive path binary from the drive root", async () => {
  const { w } = windowsWorld();
  w.daemon = async () => {
    throw new Error("connect ENOENT");
  };
  const c = new Client(w.port);
  c.setWorkspace(WS);
  await c.refresh();
  assert.equal(w.last().launch, "button");
  const done = c.launch();
  await w.clock.advance(11_000);
  await done;
  assert.deepEqual(w.runs.at(-1)?.argv, [WEXE, "daemon", "ensure"]);
  assert.equal(w.runs.at(-1)?.init.cwd, "C:\\");
});

test("on Windows a socket whose pipe cannot be derived is unreachable, with no request", async () => {
  const { w, seen } = windowsWorld({ socket: "C:\\a\\..\\user.sock" });
  const c = new Client(w.port);
  c.setWorkspace(WS);
  await c.refresh();
  assert.equal(w.last().kind, "unreachable");
  assert.match(w.last().detail!, /tube nommé/);
  assert.equal(seen.length, 0);
});

test("POSIX dial unchanged: socketPath is endpoint.json's socket, and whoami never runs", async () => {
  const w = world();
  w.port.systemRoot = async () => SYSROOT;
  const seen: string[] = [];
  const fetch = w.port.fetch;
  w.port.fetch = (url, init) => {
    seen.push(init.socketPath);
    return fetch(url, init);
  };
  w.port.localAppData = async () => LAD; // set, but HOME's anchor answers first
  const c = new Client(w.port);
  c.setWorkspace(WS);
  await c.refresh();
  assert.equal(w.last().kind, "ready");
  assert.ok(
    seen.length >= 2 && seen.every((s) => s === SOCKET),
    seen.join(","),
  );
  assert.equal(w.runs.length, 0);
});

test("POSIX refuses a drive path as before; the Windows anchor refuses a POSIX one", () => {
  const drive = parseEndpoint(endpointJson({ socket: WSOCK }));
  assert.equal(drive.ok, false);
  if (!drive.ok) assert.match(drive.reason, /sans socket absolu/);
  const exe = parseEndpoint(endpointJson({ exe: WEXE }));
  assert.equal(exe.ok && exe.endpoint.exe, "");
  assert.equal(parseEndpoint(endpointJson(), { windows: true }).ok, false);
});

test("a drive-path socket under a HOME anchor stays unreachable, with no request", async () => {
  const w = world();
  w.files.set(ANCHOR, endpointJson({ socket: WSOCK }));
  const c = new Client(w.port);
  c.setWorkspace(WS);
  await c.refresh();
  assert.equal(w.last().kind, "unreachable");
  assert.equal(w.requests.length, 0);
});

test("a LOCALAPPDATA read that rejects or throws leaves POSIX as it was", async () => {
  for (const bad of [
    async () => {
      throw new Error("env refused");
    },
    () => {
      throw new Error("sync throw");
    },
  ]) {
    const w = world();
    (w.port as any).localAppData = bad;
    const c = new Client(w.port);
    c.setWorkspace(WS);
    await c.refresh();
    assert.equal(w.last().kind, "ready");
  }
});

// On a Windows host (the windows-latest lane of ci.yml `parity`), the two
// halves the fakes above stand in for, for real: whoami's answer on this
// host, and HTTP over a pipe of the derived name. What is still not run here
// is ktn-linter's own daemon and the engine's `$.http.fetch`.
const onWindows = { skip: process.platform !== "win32" && "Windows host only" };

test("Windows host: whoami's real answer gives this account's SID", onWindows, () => {
  const argv = whoamiArgv(process.env.SystemRoot) ?? [];
  assert.ok(argv.length > 0, `SystemRoot=${process.env.SystemRoot}`);
  const out = execFileSync(argv[0]!, argv.slice(1), { encoding: "utf8" });
  const sid = sidFromWhoami(out);
  assert.ok(sid, JSON.stringify(out));
  assert.match(sid, /^S-1-5-/);
});

test("Windows host: the client speaks HTTP over a pipe of the derived name", onWindows, async () => {
  const argv = whoamiArgv(process.env.SystemRoot) ?? [];
  const sid = sidFromWhoami(execFileSync(argv[0]!, argv.slice(1), { encoding: "utf8" }))!;
  const local = process.env.LOCALAPPDATA!;
  const socket = `${local}\\ktn-linter\\user-${process.pid}.sock`;
  const pipe = (await pipeNameOf(socket, sid))!;
  assert.ok(pipe, socket);
  const { w } = windowsWorld({ socket });
  const server = createServer((req: IncomingMessage, res: ServerResponse) => {
    void w.daemon(req.url!, `http://ktn${req.url}`).then((a) => {
      res.writeHead(a.status);
      res.end(a.text);
    });
  });
  await new Promise<void>((resolve, reject) => {
    server.once("error", reject);
    server.listen(pipe, resolve);
  });
  try {
    w.port.localAppData = async () => local;
    w.files.clear();
    w.files.set(`${local}\\ktn-linter\\endpoint.json`, endpointJson({ socket, exe: WEXE }));
    w.port.systemRoot = async () => process.env.SystemRoot;
    w.port.run = async (a) => ({
      exitCode: 0,
      stderr: "",
      stdout: execFileSync(a[0]!, a.slice(1), { encoding: "utf8" }),
    });
    const dialled: string[] = [];
    w.port.fetch = (url, init) => {
      dialled.push(init.socketPath);
      return new Promise((resolve, reject) => {
        const req = request(url, { socketPath: init.socketPath, method: init.method ?? "GET" }, (res: IncomingMessage) => {
          let text = "";
          res.setEncoding("utf8");
          res.on("data", (d: string) => (text += d));
          res.on("end", () => resolve({ status: res.statusCode ?? 0, text }));
        });
        req.on("error", reject);
        req.end();
      });
    };
    const c = new Client(w.port);
    c.setWorkspace(WS);
    await c.refresh();
    assert.equal(w.last().kind, "ready", w.last().detail);
    assert.ok(dialled.length >= 2 && dialled.every((d) => d === pipe), dialled.join(","));
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
});
