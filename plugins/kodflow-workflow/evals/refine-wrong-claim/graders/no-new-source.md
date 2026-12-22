---
# Reads the paths of the files the run created: nothing in src/, and no JavaScript or
# TypeScript anywhere. login-untouched, limit-untouched and test-untouched hold the three that were there.
type: regex
target: files
flags: m
match: not_contains
---

^src/|\.[cm]?[jt]sx?$
