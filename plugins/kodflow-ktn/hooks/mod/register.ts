// register.ts — kodflow-ktn's function hooks: the one module that touches `$`.
//
// The mod COMPLETES ktn-linter's hooks and replaces none (decision of
// 2026-10-14, kodflow/ktn-linter#774): the command hooks keep delivering the
// findings to the model through the daemon's socket, everywhere, Kepler
// included. So nothing here hooks a tool call (no `tool.call`, no
// `classic.PreToolUse` / `PostToolUse`): CI asserts it on the validator's
// report.
//
// Every hook is registered unconditionally and is inert until the session
// proves to be a Go project:
//   - nothing draws in a `-p` run, the Agent SDK or Kepler's launch mode
//     (`$.session.surfaces()` empty, #774): the mod stays inert there;
//   - under the version floor it says so once and does nothing else;
//   - `session.start` registers the command and hands the probe to the
//     background: it never waits on it, and it never calls the daemon;
//   - the ONE reconciliation point is `turn.complete` of the main loop and
//     `classic.SessionStart` after a /clear, /resume or fork: the root moved
//     (`/cd`, a worktree), a folder gained its go.mod, `$.state` came back
//     empty, a timer a hook refused — each is caught there and nowhere else.
//
// The daemon is reached through client.ts (pure, port-injected) and drawn by
// view.ts (pure): what is here is the port and the wiring.
//
// The pane (#777) is opened by /ktn-view, or at the start with `autoOpen`
// (off by default: the engine seats an unasked pane only from 144 columns,
// and once the person has opened it, it seats it again from 110, session
// after session — measured by #774). While it is placed, and only then, a
// tick long-polls the daemon; closed, no timer is left.
//
// The tree is windowed by the mod (#787, `scrolling: window`, the default):
// the daemon serves WINDOW_ROWS nodes from an offset, `$.state` keeps that
// snapshot under WINDOW_MAX_CHARS, the render stays pure and draws the rows
// of ITS body from ONE offset it re-clamps, and `ui.scroll` moves that offset
// with the snapshot's total — asking for the next window, detached, near an
// edge. `scrolling: native` is the way back to #777's native scrolling.

import type { Register } from "claude-code";
import type { KtnActivation, KtnDaemon, KtnModel, KtnSnap, KtnTree } from "../../types";
import { Client, type Port, type UiLink } from "./client.ts";
import {
  COMMAND,
  MIN_ENGINE,
  PANE_ID,
  PROBE_MAX_CALLS,
  PROBE_MAX_MS,
  SEVERITIES,
} from "./contract.ts";
import { atLeast } from "./engine.ts";
import {
  parseActivation,
  resolveProject,
  verdictOf,
  workspaceRoot,
  worthReprobing,
  type Activation,
  type Resolution,
} from "./project.ts";
import { band, capWindow, nextWindow, pane, safe, scrolled, stateLine, statusText } from "./view.ts";

const SNAP = { plugin: "kodflow-ktn", key: "snap" } as const;
const TREE = { plugin: "kodflow-ktn", key: "tree" } as const;
const EXPANDED = { plugin: "kodflow-ktn", key: "expanded" } as const;
const OFFSET = { plugin: "kodflow-ktn", key: "offset" } as const;
const FILTER = { plugin: "kodflow-ktn", key: "filter" } as const;

// The module's own copy: the fast source. A reload starts it over, and the
// next reconciliation rebuilds it from the disk; `$.state` keeps what is drawn.
let snap: KtnSnap = { activation: "probing" };
let resolution: Resolution | undefined;
let probing = false;
let started = false;
let activation: Activation = "auto";
let client: Client | undefined;
let lastStatus: string | undefined;
let autoOpen = false;
/** The dir: and file: ids opened in the pane. */
let expanded: string[] = [];
/**
 * The web UI's bootstrap link. Held HERE and drawn in the pane's tree alone:
 * never in `$.state`, which any plugin reads, never in the command's text,
 * which the model reads.
 */
let uiLink: UiLink | undefined;
/** `window` (the mod windows the tree, #787) or `native` (#777, the rollback). */
let scrolling: "window" | "native" = "window";
/** The windowed pane's first row; `$.state` holds the copy every surface reads. */
let offset = 0;
/** Rows the last windowed render gave its head, so a scroll clamps to the tree's rows. */
let headRows = 0;
/** The snapshot last written, for the scroll's edge check without a read. */
let heldTree: KtnTree | undefined;
/** The severities shown, empty for all. */
let filter: string[] = [];
/** The finding whose detail the pane shows. */
let detail: string | undefined;

// $.state takes JSON data: no undefined anywhere in it
const plain = <T>(v: T): T => JSON.parse(JSON.stringify(v));

/** Writes a transition twice: the module's variable, then `$.state`. */
async function publish($: any, next: KtnSnap): Promise<void> {
  snap = plain(next);
  await $.state.set(SNAP, snap).catch(() => undefined);
}

/** The status line, written only when its text changes. */
function status($: any): void {
  const text = statusText(snap);
  if (text === lastStatus) return;
  lastStatus = text;
  $.ui.status(text);
}

const isLive = (a: KtnActivation) => a !== "inert" && a !== "floor";

/** Leaving a Go project: no timer, no request, nothing on screen. */
function standDown($: any): void {
  client?.stop();
  lastStatus = undefined;
  uiLink = undefined;
  $.ui.status(undefined);
  void $.ui.close({ id: PANE_ID }).catch(() => undefined);
}

/** Whether this mod's pane is placed now, by the engine's own record. */
async function placed($: any): Promise<boolean> {
  const panes = await $.ui.panes().catch(() => []);
  return panes.some((p: any) => p.id === PANE_ID && p.isPlaced);
}

/** Opens the pane and starts the tick when the surface placed it. */
async function openPane($: any): Promise<boolean> {
  const r = await $.ui.open({ id: PANE_ID, title: "ktn" }).catch(() => undefined);
  const isPlaced = r?.isPlaced === true;
  if (isPlaced) client?.setTicking(true);
  return isPlaced;
}

async function writeTree($: any, model: KtnModel): Promise<void> {
  const nodes = scrolling === "window" ? capWindow(model.nodes) : model.nodes;
  const tree: KtnTree = {
    workspace: snap.workspace ?? "",
    nodes,
    truncated: model.truncated || nodes.length < model.nodes.length,
    hidden: model.hidden,
  };
  if (scrolling === "window") {
    tree.from = model.from;
    tree.total = model.total;
  }
  heldTree = tree;
  await $.state.set(TREE, plain(tree)).catch(() => undefined);
}

/** The windowed pane's offset, written where every surface reads it. */
async function setOffset($: any, next: number): Promise<void> {
  offset = next;
  await $.state.set(OFFSET, next).catch(() => undefined);
}

/** A press on a finding: its detail, or none when it is the one shown. */
function inspect($: any, id: string): void {
  detail = detail === id ? undefined : id;
  $.ui.invalidate("ui.render");
}

/** `/ktn-view filtre error,warning`: the severities shown, none for all. */
async function setFilter($: any, words: string): Promise<string> {
  const asked = words.split(/[\s,]+/).filter(Boolean);
  const known = asked.filter((w) => (SEVERITIES as readonly string[]).includes(w));
  filter = [...new Set(known)];
  detail = undefined;
  await $.state.set(FILTER, filter).catch(() => undefined);
  await setOffset($, 0);
  client?.setFilter(filter);
  client?.nudge();
  const left = asked.filter((w) => !known.includes(w));
  const said = filter.length ? `ktn: filtre ${filter.join(", ")}` : "ktn: filtre retiré";
  return left.length ? `${said} (ignoré : ${left.join(", ")} ; attendu : ${SEVERITIES.join(", ")})` : said;
}

/** A press on a directory or a file of the tree: open it, or fold it. */
async function toggle($: any, id: string): Promise<void> {
  if (!client) return;
  expanded = expanded.includes(id) ? expanded.filter((x) => x !== id) : [...expanded, id];
  await $.state.set(EXPANDED, expanded).catch(() => undefined);
  client.setExpand(expanded);
  client.nudge();
}

/** "Ouvrir l'UI web": a fresh link, kept in the module, drawn in the pane. */
async function openUi($: any): Promise<void> {
  if (!client) return;
  const r = await client.mint();
  if ("error" in r) {
    $.ui.toast(`ktn: UI web indisponible (${r.error})`);
    return;
  }
  uiLink = r;
  $.ui.invalidate("ui.render");
}

/** The engine, as client.ts sees it. */
function portOf($: any, canRun: boolean): Port {
  return {
    now: () => $.clock.now(),
    after: (ms, fn) => $.clock.after(ms, fn),
    read: (path) => $.fs.read(path),
    home: () => $.env.get("HOME"),
    localAppData: () => $.env.get("LOCALAPPDATA"),
    systemRoot: () => $.env.get("SystemRoot"),
    fetch: (url, init) => $.http.fetch(url, init),
    run: canRun ? (argv, init) => $.process.run(argv, init) : undefined,
    emit: (daemon: KtnDaemon, model: KtnModel | undefined) => {
      if (snap.activation !== "active") return;
      void publish($, { ...snap, daemon }).then(() => status($));
      if (model) void writeTree($, model);
    },
  };
}

/**
 * The activation probe: at most three listings and 250 ms, walked up from
 * the session's root (never `repo().root`, which names the MAIN working tree
 * of a linked worktree and would turn every Kepler worktree off).
 */
async function probe($: any): Promise<void> {
  if (probing) return;
  probing = true;
  try {
    const root: string = await $.session.root();
    const t0: number = await $.clock.now();
    const r = await resolveProject(root, (dir) => $.fs.list(dir), {
      maxCalls: PROBE_MAX_CALLS,
      expired: async () => (await $.clock.now()) - t0 > PROBE_MAX_MS,
    });
    resolution = r;
    const verdict = verdictOf(r, activation);
    const was = snap.activation;
    if (verdict !== "active") {
      await publish($, { activation: verdict, root });
      if (was === "active") standDown($);
      return;
    }
    const workspace = workspaceRoot(r);
    const same = was === "active" && snap.workspace === workspace;
    await publish($, {
      activation: "active",
      root,
      workspace,
      daemon: same ? snap.daemon : { kind: "loading", launch: "none" },
    });
    if (!same) {
      expanded = [];
      uiLink = undefined;
      detail = undefined;
      heldTree = undefined;
      client?.setExpand([]);
      await setOffset($, 0);
    }
    client?.setWorkspace(workspace);
    status($);
    // Off the start's path: the hook that probed has returned long ago
    if (!same) void client?.refresh();
    if (!same && autoOpen) await openPane($);
  } finally {
    probing = false;
  }
}

/**
 * The one reconciliation point. Walks again when the root moved or the last
 * walk could still change its mind, puts the snapshot back in `$.state` when
 * it came back empty (a /clear, a worker that was replaced), re-arms a timer
 * that never fired, and refreshes the status line with a request that waits
 * on nothing (`wait=0`).
 */
async function reconcile($: any): Promise<void> {
  if (!started || !isLive(snap.activation)) return;
  const root: string | undefined = await $.session.root().catch(() => undefined);
  if (root !== undefined && (root !== snap.root || worthReprobing(resolution)))
    await probe($);
  const held = await $.state.get(SNAP).catch(() => undefined);
  if (held && held.value === undefined) await publish($, snap);
  if (snap.activation !== "active" || !client) return;
  // A pane the engine placed since (a wider terminal, a surface attaching)
  // starts the tick; one that went away stops it
  client.setTicking(await placed($));
  await client.reconcile();
  if (!client.ticking) void client.refresh({ waitS: 0 });
}

/** The session's start, or a surface attaching to a session that had none. */
async function start($: any, surfaces: readonly string[]): Promise<void> {
  started = true;
  const v = await $.session.version().catch(() => undefined);
  if (!atLeast(v?.base ?? v?.version, MIN_ENGINE)) {
    await publish($, { activation: "floor" });
    $.ui.status(`Claude Code ${MIN_ENGINE} ou plus requis`);
    return;
  }
  // Host commands are the CLI's (`$.process` is "CLI only"): on a session
  // the terminal does not draw, the button becomes a command to copy
  const canRun = surfaces.includes("terminal");
  client = new Client(portOf($, canRun));
  client.windowed = scrolling === "window";
  // A hot reload keeps $.state: the person's opened folders come back
  const held = await $.state.get(EXPANDED).catch(() => undefined);
  if (Array.isArray(held?.value)) {
    expanded = held.value.filter((x: unknown) => typeof x === "string").slice(0, 500);
    client.setExpand(expanded);
  }
  const kept = await $.state.get(FILTER).catch(() => undefined);
  if (Array.isArray(kept?.value)) {
    filter = kept.value.filter((x: unknown) => (SEVERITIES as readonly string[]).includes(x as string));
    client.setFilter(filter);
  }
  await $.command
    .register({
      name: "ktn-view",
      description: "ktn-linter : état du daemon et constats du projet Go",
    })
    .catch((err: unknown) =>
      $.ui.log(`kodflow-ktn: /${COMMAND} refusé : ${String(err)}`, {
        to: "debug",
      }),
    );
  await publish($, { activation: "probing" });
  // Detached: the probe's listings are not the start's to wait on
  void probe($).catch(() => undefined);
}

function commandText(): string {
  switch (snap.activation) {
    case "active":
      return `${stateLine(snap).text.replace("ktn · ", "ktn: ")} (workspace ${snap.workspace ?? "?"})`;
    case "undetermined":
      return "ktn: projet indéterminé (sonde interrompue) ; activation: always pour forcer";
    case "probing":
      return "ktn: sonde du projet en cours";
    case "floor":
      return `ktn: Claude Code ${MIN_ENGINE} ou plus requis`;
    default:
      return "ktn: pas un projet Go";
  }
}

/** The launch button's action: a person's act, so the breaker gives way. */
function launch(): void {
  if (!client) return;
  client.userAction();
  void client.launch();
}

export const register: Register = (on, options) => {
  activation = parseActivation(options.activation);
  autoOpen = options.autoOpen === true;
  scrolling = options.scrolling === "native" ? "native" : "window";

  // ONE session.start: two without a matcher keep the module from loading
  on("session.start", async ($, e, next) => {
    const surfaces = await $.session.surfaces().catch(() => []);
    if (surfaces.length === 0) {
      await publish($, { activation: "inert" });
      return next(e);
    }
    const result = next(e);
    await start($, surfaces);
    return result;
  }).catch(($, e, next) => next(e));

  // A host that attaches its first surface after the start
  on("session.attach", async ($, e, next) => {
    const result = await next(e);
    if (!started && snap.activation === "inert")
      await start($, await $.session.surfaces().catch(() => [e.surface])).catch(
        () => undefined,
      );
    return result;
  }).catch(($, e, next) => next(e));

  on("turn.complete", async ($, e, next) => {
    const result = await next(e);
    if (e.agentId === undefined) void reconcile($).catch(() => undefined);
    return result;
  }).catch(($, e, next) => next(e));

  on("classic.SessionStart", async ($, e, next) => {
    const result = await next(e);
    void reconcile($).catch(() => undefined);
    return result;
  }).catch(($, e, next) => next(e));

  // The name is spelled out (COMMAND) so the validator reads the matcher.
  // Answers from what the module holds: never a daemon call, which would
  // hold the prompt up to 30 s (#774). A person's act: the breaker gives way
  // and a refresh leaves in the background.
  on("command.run", { command: "ktn-view" }, async ($, e) => {
    const arg = String(e.args ?? "").trim().toLowerCase();
    if (arg === "filtre" || arg.startsWith("filtre ")) return { text: await setFilter($, arg.slice(6)) };
    if (arg === "off" || arg === "close") {
      client?.setTicking(false);
      await $.ui.close({ id: PANE_ID }).catch(() => undefined);
      return { text: "ktn: panneau fermé" };
    }
    // Out of a Go project: the text alone, no pane
    if (snap.activation === "active" && client) {
      await openPane($);
      client.nudge();
    }
    return { text: commandText() };
  });

  // The person closed the pane (its mark, ctrl+x x): the tick goes with it
  on("ui.close", async ($, e, next) => {
    const result = await next(e);
    if (e.id === PANE_ID) client?.setTicking(false);
    return result;
  }).catch(($, e, next) => next(e));

  on("ui.render", { component: "Pane", requestId: "ktn-view" }, async ($, e) => {
    const els: any = $.ui.resolve(e);
    const held = (await $.state.get(SNAP).catch(() => undefined))?.value ?? snap;
    const tree = (await $.state.get(TREE).catch(() => undefined))?.value;
    const now: number = await $.clock.now();
    const link =
      uiLink && (uiLink.expiresAt === 0 || uiLink.expiresAt > now)
        ? { url: uiLink.url, label: uiLink.url.split("#")[0]! }
        : undefined;
    let win: { offset: number; bodyRows: number } | undefined;
    if (scrolling === "window") {
      const shared = (await $.state.get(OFFSET).catch(() => undefined))?.value;
      const rows = Number((e.props as any)?.scroll?.bodyRows);
      win = { offset: typeof shared === "number" ? shared : offset, bodyRows: Number.isFinite(rows) ? rows : 0 };
    }
    return safe(els, () =>
      pane(els, { snap: held, tree, link, now, window: win, filter, detail, onLayout: (rows: number) => {
        headRows = Math.max(0, (win?.bodyRows ?? 0) - rows);
      } }, {
        launch,
        toggle: (id) => void toggle($, id),
        openUi: () => void openUi($),
        inspect: (id) => inspect($, id),
      }),
    );
  });

  // The windowed pane's scroll (#787): the mod moves its own offset, with
  // the snapshot's total (never `e.contentRows`, which counts the rows drawn)
  // and the rows this site's body gives the tree; the engine's own window is
  // kept at the top. Near an edge of what is held, the next window is asked
  // for, detached on the clock: the hook never waits on the daemon.
  on("ui.scroll", { component: "Pane", requestId: "ktn-view" }, async ($, e, next) => {
    if (scrolling !== "window") return next(e);
    // After a hot reload the module's copy is gone; `$.state` kept it
    heldTree ??= (await $.state.get(TREE).catch(() => undefined))?.value;
    const tree = heldTree;
    if (!tree) return next(e);
    const total = tree.total ?? tree.nodes.length;
    const rows = Math.max(1, e.bodyRows - headRows);
    // The offset the renders read: after a hot reload the module's is 0
    const shared = (await $.state.get(OFFSET).catch(() => undefined))?.value;
    const from = typeof shared === "number" ? shared : offset;
    const moved = scrolled(from, e.by, total, rows);
    if (moved !== from) {
      await setOffset($, moved);
      $.ui.invalidate("ui.render");
    }
    const ask = nextWindow(tree, moved, rows);
    if (ask !== undefined && client?.setWindow(ask)) $.clock.after(0, () => client?.nudge());
    return next({ ...e, offset: 0 });
  }).catch(($, e, next) => next(e));

  // The band above the prompt, while there is something to act on
  on("ui.render", { component: "AbovePrompt" }, async ($, e, next) => {
    const els: any = $.ui.resolve(e);
    const held = (await $.state.get(SNAP).catch(() => undefined))?.value ?? snap;
    const tree = safe(els, () => band(els, held, { launch }));
    return tree ?? next(e);
  });
};
