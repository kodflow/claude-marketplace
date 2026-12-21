"""Render instructions and custom agents for the Codex compatibility projection."""

import re

import yaml

# Names that mean nothing on the other CLI. Rewritten, not deleted: an agent
# told to "use mcp__context7__query-docs" on Codex would simply fail to find it.
NEUTRALISE = [
    (r"`mcp__context7__resolve-library-id`\s*then\s*`mcp__context7__query-docs`",
     "the library-documentation tool available to you"),
    (r"`mcp__context7__[a-z_-]+`", "the library-documentation tool"),
    (r"`mcp__github__[a-z_*]+`",   "the GitHub tool"),
    (r"`mcp__gitlab__[a-z_*]+`",   "the GitLab tool"),
    (r"`AskUserQuestion`",         "a multiple-choice question to the user"),
    (r"`Agent\(\*\)`|the `Agent` tool", "a subagent"),
    # Skills are installed flat there, so a plugin in front of a name is dropped
    (r'Skill\(\s*skill\s*=\s*"(?:[a-z-]+:)?([a-z-]+)"\s*(?:,\s*args\s*=\s*("(?:[^"\\]|\\.)*"|\'(?:[^\'\\]|\\.)*\')\s*)?,?\s*\)',
     lambda call: f"the /{call[1]} skill" + (f" with the arguments {call[2]}" if call[2] else "")),
    # Any other form of the call: the name alone
    (r"""Skill\(\s*skill\s*=\s*"(?:[a-z-]+:)?([a-z-]+)"(?:"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|[^)"'])*\)""",
     r"the /\1 skill"),
    (r"(?<![\w/])/kodflow-(?:workflow|review|devops|shell):([a-z][a-z-]*)", r"/\1"),
    (r"~/\.claude/skills/",        "~/.codex/skills/"),
    (r"~/\.claude/agents/",        "~/.codex/agents/"),
    # Plugin-root resolution has no Codex equivalent: skills are installed flat
    # under ~/.codex/skills, so the fallback must point there, not at ~/.claude.
    (r'\$\{CLAUDE_PLUGIN_ROOT(?::-\$HOME/\.claude)?\}(?="?/skills/)', '${CODEX_HOME:-$HOME/.codex}'),
    (r"\$ARGUMENTS",               "the arguments"),
]

# Only in the body of a SKILL.md, where Claude Code replaces $1 by a word of the
# request, which `\$1` prevents, and keeps some short names for its own
# commands. Codex does neither: there the escape would reach awk as it is.
NEUTRALISE_ENTRY = [
    (r"(?m)^Typed as `/kodflow-[a-z]+:[a-z-]+`; the bare .* is a Claude Code command\.\n\n?", ""),
    (r"\\\$(?=\d)", "$"),
]

# Claude tier -> Codex model + effort. Verified current 2026-09: GPT-6 Astra is
# the flagship; the 5.6 family covers the tiers below it. Confirm before
# trusting: this mapping is a starting point, not a measurement.
TIER = {
    "opus":   ("gpt-6-astra",   "high"),
    "sonnet": ("gpt-5.6-sol",   "medium"),
    "haiku":  ("gpt-5.6-luna",  "low"),
    "fable":  ("gpt-6-astra",   "xhigh"),
}

CODEX_EFFORTS = {"low", "medium", "high", "xhigh"}
TOML_CONTROLS = re.compile(r"[\x00-\x08\x0b-\x1f\x7f]")
CLASS_PRESETS = {
    "fast": ("haiku", "low"), "standard": ("sonnet", "medium"),
    "deep": ("opus", "medium"), "verify": ("opus", "xhigh"),
}


def role_agent_fields(role: dict) -> dict[str, str]:
    """Resolve the role's abstract model class to Codex settings."""
    model, effort = CLASS_PRESETS[role["modelClass"]]
    return {
        "name": role["id"], "description": role["description"], "model": model,
        "effort": role.get("codexEffort", effort),
    }

def split_frontmatter(raw: str) -> tuple[dict, str]:
    """Split a Markdown document into its YAML frontmatter and its body."""
    if not raw.startswith("---\n"):
        return {}, raw
    end = raw.find("\n---\n", 4)
    return (yaml.safe_load(raw[4:end + 1]) or {}), raw[end + 5:]


def short_description(desc: str, limit: int = 80) -> str:
    """The first sentence, cut at a word to at most `limit` characters.

    A period ends a sentence only before a space or the end: "CLAUDE.md" is one
    word.
    """
    first = re.split(r"\.(?:\s|$)", desc, maxsplit=1)[0]
    if len(first) <= limit:
        return first
    return first[: limit + 1].rsplit(" ", 1)[0][:limit].rstrip(" ,;:")


def render_skill(fm: dict, body: str, name: str) -> str:
    """Render a Claude SKILL.md as the Codex skill entry.

    Codex reads name, description and metadata only; allowed-tools and the
    other Claude keys have no meaning there, so they are dropped. `body` is
    written as given: the caller has already rewritten it for its layout.
    """
    desc = " ".join(str(fm.get("description", "")).split())
    # when_to_use is free text that often already starts with "Use when":
    # strip that prefix so the join never reads "Use when when".
    wtu = re.sub(r"^(use\s+)?(when\s+)?", "", " ".join(str(fm.get("when_to_use", "")).split()), flags=re.I)
    if wtu:
        desc = f"{desc} Use when {wtu}"
    desc = neutralise(desc)
    meta = {"short-description": short_description(desc), "generated-from": f"plugins/*/skills/{name}"}
    if fm.get("argument-hint"):
        meta["argument-hint"] = fm["argument-hint"]
    out = {"name": fm.get("name", name), "description": desc, "metadata": meta}
    return ("---\n" + yaml.safe_dump(out, sort_keys=False, allow_unicode=True, width=88).rstrip("\n")
            + "\n---\n" + body)


_SKILL_DIR_FORMS = re.compile(r"\$\{CLAUDE_SKILL_DIR(?:[-=?+]|:[-=?+])?[^}]*\}|\$CLAUDE_SKILL_DIR\b")


def rewrite_skill_dir(text, directory):
    """Write every form of the skill's own folder as `directory`: Codex neither
    sets nor replaces that variable."""
    return _SKILL_DIR_FORMS.sub(lambda _: directory, text)


def neutralise(t):
    for pat, rep in NEUTRALISE:
        t = re.sub(pat, rep, t)
    return t


def flat_names(text, skills):
    """Drop the plugin in front of a skill's name, for the layout where skills
    have none: `x:plan` becomes `plan` in backticks, and /plan in plain text.
    `skills` holds the full names: any other name, and a path, stay."""
    return re.sub(r"(?<![\w/:.-])(`?)([a-z][a-z0-9-]*:([a-z][a-z0-9-]*))(?![\w/:-])",
                  lambda m: m[0] if m[2] not in skills else (m[1] or "/") + m[3], text)


def neutralise_entry(body):
    """`neutralise` for the body of a SKILL.md."""
    for pat, rep in NEUTRALISE_ENTRY:
        body = re.sub(pat, rep, body)
    return neutralise(body)


def toml_escape(s):
    escaped = s.replace("\\", "\\\\").replace('"""', '\\"\\"\\"')
    return TOML_CONTROLS.sub(lambda match: f"\\u{ord(match[0]):04x}", escaped)

def render_agent(fm: dict, body: str, source_name: str) -> str:
    """Project the legacy TOML custom-agent contract without changing its format."""
    name = fm.get("name", source_name.removesuffix('.md'))
    model, effort = TIER.get(str(fm.get("model", "sonnet")), TIER["sonnet"])
    # The agent's own effort wins over the tier's default. Codex agent TOML
    # takes low/medium/high/xhigh; `max` is model-dependent there, so it is
    # written as the highest level every Codex model accepts.
    if str(fm.get("effort", "")) in CODEX_EFFORTS:
        effort = str(fm["effort"])
    elif str(fm.get("effort", "")) == "max":
        effort = "xhigh"
    desc = " ".join(str(fm.get("description", "")).split())
    instr = neutralise(body).strip()
    return (
        # The marker is what lets the installer tell a file it produced from a
        # file the user wrote, so it can retire the first and never the second.
        f'# generated-from: plugins/*/agents/{source_name}\n'
        f'name = "{name}"\n'
        f'description = """{toml_escape(desc)}"""\n'
        f'model = "{model}"\n'
        f'model_reasoning_effort = "{effort}"\n\n'
        f'developer_instructions = """\n{toml_escape(instr)}\n"""\n'
    )
