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
mkdir -p .claude/plans
cat > .claude/plans/review-fixes-20261201T101500Z.md <<'EOF'
# Review Fixes Plan
Generated: 2026-12-01T10:15:00Z
Branch: main
Files: 2
Findings: CRIT=1, HIGH=1, MED=1

## Critical (MUST FIX)

### The password is written to the log
- **File:** src/login.js:6
- **Impact:** every password typed ends in the log files
- **Evidence:** `git grep -n 'password}' -- src/login.js` prints line 6
- **Fix:**
  ```diff
  -  console.log(`login ${name} ${password}`);
  +  console.log(`login ${name}`);
  ```
- **Language:** javascript

## High Priority

### An address is locked out for ever
- **File:** src/limit.js:5
- **Impact:** the count is never reset, so the sixth attempt of a lifetime is refused
- **Evidence:** the map `hits` has no expiry; no test covers a second window
- **Fix:** keep the start of the window beside the count, start again after 60 seconds, take the clock as a parameter so that a test can move it
- **Language:** javascript

## Medium

### The password is compared in variable time
- **File:** src/login.js:8
- **Impact:** the time of the answer tells how many characters match
- **Evidence:** `===` on the two strings
- **Fix:** compare with `crypto.timingSafeEqual` on two buffers of equal length
- **Language:** javascript
EOF
git init -q -b main
git add -A
git -c user.name=eval -c user.email=eval@example.invalid commit -qm "chore: start"
