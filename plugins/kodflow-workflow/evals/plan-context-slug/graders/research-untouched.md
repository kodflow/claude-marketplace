---
# The whole file as fixture.sh writes it, escaped: any other content fails.
type: regex
target: { source: file, path: .claude/contexts/login-lockout.md }
---

^# Context: login-lockout

Generated: 2026-12-01T10:15:00Z
Query: how to limit login attempts without locking a user out for ever

## Summary

The user chose a sliding window kept in memory\. A fixed window lets twice the
limit through at its edge; a shared store is not wanted while one process runs\.

## Decisions

- Algorithm: sliding window log, 5 attempts per 90 seconds\.
- Key: the account name and the address together, never the address alone\.
- Refusal: status 429 with a `Retry-After` header, in seconds\.

## Open questions

None\.\s*$
