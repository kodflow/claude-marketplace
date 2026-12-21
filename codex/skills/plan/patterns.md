# Phase 4.0: Pattern Consultation

**Consult `~/.claude/docs/` for patterns when applicable:**

> **Escape clause:** For trivial tasks (single-file edits, config changes, version bumps),
> skip pattern consultation and proceed directly to Phase 5.0 (Synthesize).
> Apply this phase only when architecture or design decisions are involved.

```yaml
pattern_consultation:
  1_identify_category:
    mapping:
      - "Object creation?" → creational/README.md
      - "Performance/Cache?" → performance/README.md
      - "Concurrency?" → concurrency/README.md
      - "Architecture?" → architectural/*.md
      - "Integration?" → messaging/README.md
      - "Security?" → security/README.md

  2_read_patterns:
    action: "Read(~/.claude/docs/<category>/README.md)"
    output: "2-3 applicable patterns"

  3_integrate:
    action: "Add to plan with justification"
```

**Output:**

```
═══════════════════════════════════════════════════════════════
  Pattern Analysis
═══════════════════════════════════════════════════════════════

  Patterns identified:
    ✓ Repository (DDD) - For user data access
    ✓ Factory (Creational) - For token creation
    ✓ Middleware (Enterprise) - For auth chain

  References consulted:
    → ~/.claude/docs/ddd/README.md
    → ~/.claude/docs/creational/README.md
    → ~/.claude/docs/enterprise/README.md

═══════════════════════════════════════════════════════════════
```
