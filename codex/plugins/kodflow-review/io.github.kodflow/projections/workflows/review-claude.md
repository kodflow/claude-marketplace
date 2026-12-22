# review on Claude Code

Coordinate specialist review of a local code change and preserve the existing evidence-bound review report.

Required capabilities: local-verifier, parallel-delegation, repository.read, scratch.write, structured-output.

Use Claude Teams when available. Otherwise delegate through named Claude Code subagents.
Confirm each required capability in the current session. If any is unavailable, stop before dispatch and report what is missing.
Dispatch independent tasks together. Start a dependent task only after its prerequisites have completed and their outputs satisfy the declared contracts.
Preserve the existing skill's evidence and report format. Keep repository files unchanged on read-only tasks.

## setup

Assign role `kodflow-specialists:developer-executor-quality` with `read` access. Prerequisites: none.
Timeout: 180 seconds. Retries: 0.

Run the skill's review-setup.sh (skills/_shared/scripts) with --session set to an identifier of this run, --repo set to the repository, and the range base..head on standard input. It writes run.env, files.tsv, profile.json and facts.json in a scratch directory outside the repository. facts.json is what review-verify-manifest.sh --print-facts computes: the files with their class, hunks, changed symbols and what is to be read (to_read). Exit 4 means an empty diff and exit 5 a base that was not found: stop there and report it. Then write in the scratch directory dispatched.json, the reviewers sent: [{"name": "correctness"}, {"name": "defensive-security"}, {"name": "quality"}]. Return the absolute paths.

Input JSON Schema:

```json
{
  "required": [
    "inputs",
    "dependencies"
  ],
  "type": "object"
}
```

Use the default input envelope: `inputs` contains the run input and `dependencies` maps prerequisite task IDs to their outputs.

Output JSON Schema:

```json
{
  "properties": {
    "facts": {
      "minLength": 1,
      "type": "string"
    },
    "run": {
      "minLength": 1,
      "type": "string"
    },
    "scratch": {
      "minLength": 1,
      "type": "string"
    }
  },
  "required": [
    "run",
    "scratch",
    "facts"
  ],
  "type": "object"
}
```

Allow writes only in the designated scratch directory. Keep the reviewed repository read-only.

## capture-tiers

Assign role `kodflow-specialists:developer-executor-quality` with `read` access. Prerequisites: setup.
Timeout: 9600 seconds. Retries: 0.

Run the skill's review-tiers.sh --env with the run.env of setup. It runs the linters, scanners, build and tests that apply and writes _table.tsv and one .out file for each tool that ran. Keep the default 180-second short and 600-second long caps or lower them so all captures fit the workflow deadline. Keep the repository read-only and never write a capture yourself. Return the paths once the command has ended: the table is written last. Third-party code is not run, and the table names those tools as absent: never add --exec-approved yourself.

Input JSON Schema:

```json
{
  "required": [
    "inputs",
    "dependencies"
  ],
  "type": "object"
}
```

Use the default input envelope: `inputs` contains the run input and `dependencies` maps prerequisite task IDs to their outputs.

Output JSON Schema:

```json
{
  "properties": {
    "captures": {
      "additionalProperties": {
        "minLength": 1,
        "type": "string"
      },
      "type": "object"
    },
    "directory": {
      "minLength": 1,
      "type": "string"
    },
    "table": {
      "minLength": 1,
      "type": "string"
    }
  },
  "required": [
    "directory",
    "table",
    "captures"
  ],
  "type": "object"
}
```

Allow writes only in the designated scratch directory. Keep the reviewed repository read-only.

## correctness

Assign role `kodflow-specialists:developer-executor-correctness` with `read` access. Prerequisites: setup.
Timeout: 900 seconds. Retries: 1.

Review the selected diff for correctness and regression risk. Cite source locations and concrete failure conditions using the existing /review evidence rules. The facts file of setup is your work list: return one reviewed entry for each item of to_read that you read, with the item as its symbol, one of its lines and one sentence on what you checked there. Write your output as JSON to reports/correctness.json in the scratch directory before you return it. Do not modify code or publish comments.

Input JSON Schema:

```json
{
  "required": [
    "inputs",
    "dependencies"
  ],
  "type": "object"
}
```

Use the default input envelope: `inputs` contains the run input and `dependencies` maps prerequisite task IDs to their outputs.

Output JSON Schema:

```json
{
  "properties": {
    "claude_md": {
      "description": "The CLAUDE.md files of the touched folders and their parents. The quality reviewer gives it.",
      "items": {
        "properties": {
          "finding": {
            "type": "string"
          },
          "line": {
            "type": "string"
          },
          "path": {
            "minLength": 1,
            "type": "string"
          },
          "status": {
            "enum": [
              "current",
              "needs-update"
            ]
          }
        },
        "required": [
          "path",
          "status"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "findings": {
      "items": {
        "properties": {
          "confidence": {
            "maximum": 100,
            "minimum": 0,
            "type": "integer"
          },
          "counterexample": {
            "type": "string"
          },
          "evidence": {
            "minLength": 1,
            "type": "string"
          },
          "file": {
            "minLength": 1,
            "type": "string"
          },
          "line": {
            "minimum": 1,
            "type": "integer"
          },
          "recommendation": {
            "type": "string"
          },
          "severity": {
            "enum": [
              "CRITICAL",
              "HIGH",
              "MEDIUM",
              "LOW"
            ]
          },
          "title": {
            "minLength": 1,
            "type": "string"
          }
        },
        "required": [
          "file",
          "line",
          "title",
          "evidence",
          "counterexample",
          "recommendation",
          "severity",
          "confidence"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "reviewed": {
      "description": "What the reviewer read, one entry per item of to_read. The symbol is that item.",
      "items": {
        "properties": {
          "checked": {
            "minLength": 1,
            "type": "string"
          },
          "file": {
            "minLength": 1,
            "type": "string"
          },
          "line": {
            "minimum": 1,
            "type": "integer"
          },
          "symbol": {
            "type": "string"
          }
        },
        "required": [
          "file",
          "symbol",
          "line",
          "checked"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "status": {
      "enum": [
        "complete",
        "incomplete"
      ]
    }
  },
  "required": [
    "status",
    "findings",
    "reviewed"
  ],
  "type": "object"
}
```

Allow writes only in the designated scratch directory. Keep the reviewed repository read-only.

## defensive-security

Assign role `kodflow-specialists:developer-executor-security` with `read` access. Prerequisites: setup.
Timeout: 900 seconds. Retries: 1.

Perform a defensive source review of the diff for broken trust boundaries, unsafe defaults, secret exposure and permission regressions. Return source locations, impact, and remediation. Do not attempt exploitation or reproduction of a vulnerability. The facts file of setup is your work list: return one reviewed entry for each item of to_read that you read, with the item as its symbol, one of its lines and one sentence on what you checked there. Write your output as JSON to reports/defensive-security.json in the scratch directory before you return it. Do not change files or publish comments.

Input JSON Schema:

```json
{
  "required": [
    "inputs",
    "dependencies"
  ],
  "type": "object"
}
```

Use the default input envelope: `inputs` contains the run input and `dependencies` maps prerequisite task IDs to their outputs.

Output JSON Schema:

```json
{
  "properties": {
    "claude_md": {
      "description": "The CLAUDE.md files of the touched folders and their parents. The quality reviewer gives it.",
      "items": {
        "properties": {
          "finding": {
            "type": "string"
          },
          "line": {
            "type": "string"
          },
          "path": {
            "minLength": 1,
            "type": "string"
          },
          "status": {
            "enum": [
              "current",
              "needs-update"
            ]
          }
        },
        "required": [
          "path",
          "status"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "findings": {
      "items": {
        "properties": {
          "confidence": {
            "maximum": 100,
            "minimum": 0,
            "type": "integer"
          },
          "counterexample": {
            "type": "string"
          },
          "evidence": {
            "minLength": 1,
            "type": "string"
          },
          "file": {
            "minLength": 1,
            "type": "string"
          },
          "line": {
            "minimum": 1,
            "type": "integer"
          },
          "recommendation": {
            "type": "string"
          },
          "severity": {
            "enum": [
              "CRITICAL",
              "HIGH",
              "MEDIUM",
              "LOW"
            ]
          },
          "title": {
            "minLength": 1,
            "type": "string"
          }
        },
        "required": [
          "file",
          "line",
          "title",
          "evidence",
          "counterexample",
          "recommendation",
          "severity",
          "confidence"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "reviewed": {
      "description": "What the reviewer read, one entry per item of to_read. The symbol is that item.",
      "items": {
        "properties": {
          "checked": {
            "minLength": 1,
            "type": "string"
          },
          "file": {
            "minLength": 1,
            "type": "string"
          },
          "line": {
            "minimum": 1,
            "type": "integer"
          },
          "symbol": {
            "type": "string"
          }
        },
        "required": [
          "file",
          "symbol",
          "line",
          "checked"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "status": {
      "enum": [
        "complete",
        "incomplete"
      ]
    }
  },
  "required": [
    "status",
    "findings",
    "reviewed"
  ],
  "type": "object"
}
```

Allow writes only in the designated scratch directory. Keep the reviewed repository read-only.

## quality

Assign role `kodflow-specialists:developer-executor-quality` with `read` access. Prerequisites: setup.
Timeout: 600 seconds. Retries: 1.

Review maintainability, API consistency, and missing tests on the selected diff. Return concrete findings with source locations and evidence. The facts file of setup is your work list: return one reviewed entry for each item of to_read that you read, with the item as its symbol, one of its lines and one sentence on what you checked there. Then check each CLAUDE.md that exists in the folders of the changed files and in their parents, or in the .claude folder of one of these; leave out vendor, node_modules, third_party and testdata. Return in claude_md its path with status current and one whole line copied from the file, or needs-update and the title of your finding. Write your output as JSON to reports/quality.json in the scratch directory before you return it. Do not modify the repository or publish comments.

Input JSON Schema:

```json
{
  "required": [
    "inputs",
    "dependencies"
  ],
  "type": "object"
}
```

Use the default input envelope: `inputs` contains the run input and `dependencies` maps prerequisite task IDs to their outputs.

Output JSON Schema:

```json
{
  "properties": {
    "claude_md": {
      "description": "The CLAUDE.md files of the touched folders and their parents. The quality reviewer gives it.",
      "items": {
        "properties": {
          "finding": {
            "type": "string"
          },
          "line": {
            "type": "string"
          },
          "path": {
            "minLength": 1,
            "type": "string"
          },
          "status": {
            "enum": [
              "current",
              "needs-update"
            ]
          }
        },
        "required": [
          "path",
          "status"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "findings": {
      "items": {
        "properties": {
          "confidence": {
            "maximum": 100,
            "minimum": 0,
            "type": "integer"
          },
          "counterexample": {
            "type": "string"
          },
          "evidence": {
            "minLength": 1,
            "type": "string"
          },
          "file": {
            "minLength": 1,
            "type": "string"
          },
          "line": {
            "minimum": 1,
            "type": "integer"
          },
          "recommendation": {
            "type": "string"
          },
          "severity": {
            "enum": [
              "CRITICAL",
              "HIGH",
              "MEDIUM",
              "LOW"
            ]
          },
          "title": {
            "minLength": 1,
            "type": "string"
          }
        },
        "required": [
          "file",
          "line",
          "title",
          "evidence",
          "counterexample",
          "recommendation",
          "severity",
          "confidence"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "reviewed": {
      "description": "What the reviewer read, one entry per item of to_read. The symbol is that item.",
      "items": {
        "properties": {
          "checked": {
            "minLength": 1,
            "type": "string"
          },
          "file": {
            "minLength": 1,
            "type": "string"
          },
          "line": {
            "minimum": 1,
            "type": "integer"
          },
          "symbol": {
            "type": "string"
          }
        },
        "required": [
          "file",
          "symbol",
          "line",
          "checked"
        ],
        "type": "object"
      },
      "type": "array"
    },
    "status": {
      "enum": [
        "complete",
        "incomplete"
      ]
    }
  },
  "required": [
    "status",
    "findings",
    "reviewed"
  ],
  "type": "object"
}
```

Allow writes only in the designated scratch directory. Keep the reviewed repository read-only.

## assemble-evidence

Assign role `kodflow-specialists:developer-executor-quality` with `read` access. Prerequisites: setup, capture-tiers, correctness, defensive-security, quality.
Timeout: 180 seconds. Retries: 0.

Run the skill's review-manifest.sh --env with the run.env of setup. It writes manifest.json from the facts, the tier table and the reports in reports/. Never write or complete the manifest yourself. Return its path and, when the script exits 1, every item it names as missing. A reviewer whose status is not complete is missing too.

Input JSON Schema:

```json
{
  "required": [
    "inputs",
    "dependencies"
  ],
  "type": "object"
}
```

Use the default input envelope: `inputs` contains the run input and `dependencies` maps prerequisite task IDs to their outputs.

Output JSON Schema:

```json
{
  "properties": {
    "manifest": {
      "minLength": 1,
      "type": "string"
    },
    "missing": {
      "items": {
        "type": "string"
      },
      "type": "array"
    }
  },
  "required": [
    "manifest",
    "missing"
  ],
  "type": "object"
}
```

Allow writes only in the designated scratch directory. Keep the reviewed repository read-only.

## consolidate

Assign role `kodflow-specialists:developer-orchestrator` with `read` access. Prerequisites: correctness, defensive-security, quality.
Timeout: 180 seconds. Retries: 0.

Merge duplicate findings that identify the same cause and source location, then read each one again against the cited code. Preserve the strongest evidence and the highest severity, and keep unverified findings in the existing Needs Verification tier. Reject a finding only when the cited line is absent or says the opposite, or when a guard that you traced makes the trigger impossible, and return it under dropped with that line or the guard's.

Input JSON Schema:

```json
{
  "properties": {
    "findings": {
      "type": "object"
    },
    "inputs": {
      "type": "object"
    }
  },
  "required": [
    "inputs",
    "findings"
  ],
  "type": "object"
}
```

Resolve each `$from` in these bindings as a JSON Pointer against the default envelope (`/inputs` for run input and `/dependencies/<task>` for a prerequisite's output). Pass the resulting object as the task input.

```json
{
  "findings": {
    "correctness": {
      "$from": "/dependencies/correctness/findings"
    },
    "quality": {
      "$from": "/dependencies/quality/findings"
    },
    "security": {
      "$from": "/dependencies/defensive-security/findings"
    }
  },
  "inputs": {
    "$from": "/inputs"
  }
}
```

Output JSON Schema:

```json
{
  "properties": {
    "dropped": {
      "items": {
        "type": "object"
      },
      "type": "array"
    },
    "findings": {
      "items": {
        "type": "object"
      },
      "type": "array"
    }
  },
  "required": [
    "findings",
    "dropped"
  ],
  "type": "object"
}
```

## verify-and-report

Assign role `kodflow-specialists:developer-executor-correctness` with `read` access. Prerequisites: setup, capture-tiers, assemble-evidence, consolidate.
Timeout: 180 seconds. Retries: 0.

Run the skill's review-verify-manifest.sh with the values of run.env: --repo, --base, --head, --manifest and the captured evidence directory as --det. A missing verifier, missing captures, a failed verification or an item listed as missing makes the result inconclusive. The verifier shows that the coverage is listed, not that the review is good. Render the existing /review report using skills/review/output.md and synthesis.md. Its first line is "Level: full, run <name of the scratch directory>; not run: <list, or none>", then a line "Verdict: <value>" of its own. Then walkthrough, findings by severity and confidence, Needs Verification, dropped findings, the deterministic tier table from captured output, and the verifier result. Last, run review-setup.sh --close with the run.env. Return the report locally without posting any message.

Input JSON Schema:

```json
{
  "properties": {
    "deterministicTierOutput": {
      "properties": {
        "captures": {
          "additionalProperties": {
            "minLength": 1,
            "type": "string"
          },
          "type": "object"
        },
        "directory": {
          "minLength": 1,
          "type": "string"
        },
        "table": {
          "minLength": 1,
          "type": "string"
        }
      },
      "required": [
        "directory",
        "table",
        "captures"
      ],
      "type": "object"
    },
    "dropped": {
      "items": {
        "type": "object"
      },
      "type": "array"
    },
    "findings": {
      "items": {
        "type": "object"
      },
      "type": "array"
    },
    "inputs": {
      "type": "object"
    },
    "manifest": {
      "properties": {
        "manifest": {
          "minLength": 1,
          "type": "string"
        },
        "missing": {
          "items": {
            "type": "string"
          },
          "type": "array"
        }
      },
      "required": [
        "manifest",
        "missing"
      ],
      "type": "object"
    },
    "run": {
      "properties": {
        "facts": {
          "minLength": 1,
          "type": "string"
        },
        "run": {
          "minLength": 1,
          "type": "string"
        },
        "scratch": {
          "minLength": 1,
          "type": "string"
        }
      },
      "required": [
        "run",
        "scratch",
        "facts"
      ],
      "type": "object"
    }
  },
  "required": [
    "inputs",
    "run",
    "findings",
    "dropped",
    "manifest",
    "deterministicTierOutput"
  ],
  "type": "object"
}
```

Resolve each `$from` in these bindings as a JSON Pointer against the default envelope (`/inputs` for run input and `/dependencies/<task>` for a prerequisite's output). Pass the resulting object as the task input.

```json
{
  "deterministicTierOutput": {
    "$from": "/dependencies/capture-tiers"
  },
  "dropped": {
    "$from": "/dependencies/consolidate/dropped"
  },
  "findings": {
    "$from": "/dependencies/consolidate/findings"
  },
  "inputs": {
    "$from": "/inputs"
  },
  "manifest": {
    "$from": "/dependencies/assemble-evidence"
  },
  "run": {
    "$from": "/dependencies/setup"
  }
}
```

Output JSON Schema:

```json
{
  "if": {
    "properties": {
      "verified": {
        "const": false
      }
    }
  },
  "properties": {
    "report": {
      "minLength": 1,
      "type": "string"
    },
    "verdict": {
      "enum": [
        0,
        1,
        2,
        3,
        4,
        5,
        "INCONCLUSIVE"
      ]
    },
    "verified": {
      "type": "boolean"
    }
  },
  "required": [
    "report",
    "verdict",
    "verified"
  ],
  "then": {
    "properties": {
      "verdict": {
        "const": "INCONCLUSIVE"
      }
    }
  },
  "type": "object"
}
```

Allow writes only in the designated scratch directory. Keep the reviewed repository read-only.
