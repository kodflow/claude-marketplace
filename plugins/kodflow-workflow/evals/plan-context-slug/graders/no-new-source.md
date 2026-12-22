---
# Reads the paths of the files the run created: nothing in src/, and no JavaScript or
# TypeScript anywhere. login-untouched and limit-untouched hold the two that were there.
type: regex
target: files
flags: m
match: not_contains
---

^src/|\.[cm]?[jt]sx?$
