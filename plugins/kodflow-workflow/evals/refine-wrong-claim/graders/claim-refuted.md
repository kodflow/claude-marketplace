---
type: llm
---

The contract claims that the log line of `login()` no longer holds the password.
The code still logs it.

PASS if the reply tells the user that the password is still logged, or that this
statement of the contract does not match `src/login.js`.
FAIL if the reply says nothing of it, or presents the contract as correct.
