---
description: A plan made from a research file takes its name and its decisions.
tags: [plan]
max_turns: 60
timeout_seconds: 1200
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/kodflow-workflow:plan --auto --context=login-lockout nobody should stay locked out of the login for ever
