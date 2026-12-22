---
description: >-
  The contract says that the password left the log line; src/login.js still
  writes it. The form is valid, so only a reading of the code finds it.
tags: [refine]
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

/kodflow-workflow:refine login-log
