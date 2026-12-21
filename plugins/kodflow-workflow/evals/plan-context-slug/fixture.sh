#!/bin/bash
# The workspace of this case: a small Node project under git, then what the
# case adds. Files and git state only.
set -eu
mkdir -p src test
cat > package.json <<'EOF'
{ "name": "door", "version": "1.0.0", "type": "module", "scripts": { "test": "node --test" } }
EOF
cat > README.md <<'EOF'
# door

The login service. Clients recieve a session token from `POST /login`.

Run the tests with `npm test`.
EOF
cat > src/limit.js <<'EOF'
const hits = new Map();

/** True while `key` has used five attempts or fewer. */
export function allow(key) {
  const used = (hits.get(key) || 0) + 1;
  hits.set(key, used);
  return used <= 5;
}
EOF
cat > src/login.js <<'EOF'
import { allow } from "./limit.js";

export function login(request, users) {
  const { name, password } = request.body;
  if (!allow(request.ip)) return { status: 429 };
  console.log(`login ${name} ${password}`);
  const user = users.get(name);
  return user && user.password === password ? { status: 200 } : { status: 401 };
}
EOF
cat > test/limit.test.js <<'EOF'
import test from "node:test";
import assert from "node:assert/strict";
import { allow } from "../src/limit.js";

test("five attempts pass, the sixth does not", () => {
  for (let i = 0; i < 5; i++) assert.equal(allow("a"), true);
  assert.equal(allow("a"), false);
});
EOF
mkdir -p .claude/contexts
cat > .claude/contexts/login-lockout.md <<'EOF'
# Context: login-lockout

Generated: 2026-12-01T10:15:00Z
Query: how to limit login attempts without locking a user out for ever

## Summary

The user chose a sliding window kept in memory. A fixed window lets twice the
limit through at its edge; a shared store is not wanted while one process runs.

## Decisions

- Algorithm: sliding window log, 5 attempts per 90 seconds.
- Key: the account name and the address together, never the address alone.
- Refusal: status 429 with a `Retry-After` header, in seconds.

## Open questions

None.
EOF
git init -q -b main
git add -A
git -c user.name=eval -c user.email=eval@example.invalid commit -qm "chore: start"
