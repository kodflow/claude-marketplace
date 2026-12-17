// node.d.ts — what these node:test files use of node, declared loosely.
// They run under node (`make mod-pure`), never in the engine; the engine's
// validator type-checks every .ts of the plugin all the same, with no
// @types/node, so the names node gives them are declared here.
declare module "node:test" {
  export const test: any;
}
declare module "node:assert/strict" {
  const assert: any;
  export default assert;
}
declare module "node:fs" {
  export function readFileSync(path: string | URL, encoding: "utf8"): string;
  export function readdirSync(path: string): string[];
}
declare module "node:url" {
  export function fileURLToPath(url: string | URL): string;
}
declare module "node:perf_hooks" {
  export const performance: any;
}
declare module "node:crypto" {
  export const createHash: any;
}
declare module "node:child_process" {
  export function execFileSync(file: string, args: string[], options: { encoding: "utf8" }): string;
}
declare module "node:http" {
  export type IncomingMessage = any;
  export type ServerResponse = any;
  export const createServer: any;
  export const request: any;
}
declare module "node:process" {
  const process: { env: Record<string, string | undefined>; platform: string; pid: number };
  export default process;
}
declare function setImmediate(fn: (...args: any[]) => void): unknown;
interface ImportMeta {
  url: string;
}
