#!/usr/bin/env python3
"""Generate the Codex side from the Claude side, so one source feeds both.

The skill container is nearly the same shape on both CLIs, but the frontmatter
is not a superset in either direction and the agent format is different
entirely: Codex custom agents are TOML with `developer_instructions`, not
Markdown with YAML. Generating rather than hand-porting is what keeps the two
from drifting — a hand port is correct once.
"""
import pathlib, sys

from pluginlib.codex_text import flat_names, neutralise, neutralise_entry, render_agent, render_skill, rewrite_skill_dir
from pluginlib.codex_text import split_frontmatter as split

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")

# Plugins a project enables for itself and nobody installs for the user
# (scripts/install-exclude.txt, which install.sh reads too): their skills and
# agents only make sense inside such a project, so Codex gets none of them.
def excluded_plugins(root):
    f = root / "scripts" / "install-exclude.txt"
    if not f.is_file():
        return set()
    return {l.split("#", 1)[0].strip() for l in f.read_text(encoding="utf-8").splitlines()} - {""}

EXCLUDE_PLUGINS = excluded_plugins(ROOT)

def plugin_of(path):
    return path.relative_to(ROOT).parts[1]

skills_out = ROOT / "codex" / "skills"
agents_out = ROOT / "codex" / "agents"
for d in (skills_out, agents_out):
    d.mkdir(parents=True, exist_ok=True)

# ---- skills ---------------------------------------------------------------
# Every path written below is recorded, so whatever is left over afterwards is
# output whose source is gone. Generating without pruning leaves a deleted
# skill installed on the Codex side forever, and a diff-based freshness check
# cannot see it: nothing changed, something merely failed to disappear.
written = set()
n_sk = 0
full_names = {f"{plugin_of(entry)}:{entry.parent.name}" for entry in ROOT.glob("plugins/*/skills/*/SKILL.md")
              if plugin_of(entry) not in EXCLUDE_PLUGINS}
for src in sorted(ROOT.glob("plugins/*/skills/*")):
    if not src.is_dir() or plugin_of(src) in EXCLUDE_PLUGINS: continue
    name = src.name
    dst = skills_out / name
    dst.mkdir(parents=True, exist_ok=True)
    # Where install.sh puts this skill, for the paths rooted at its own folder
    installed = f"${{CODEX_HOME:-$HOME/.codex}}/skills/{name}"
    entry = src / "SKILL.md"
    if entry.exists():
        fm, body = split(entry.read_text(encoding="utf-8"))
        # The flat install has no package root, so these documents must
        # travel with their skill rather than be linked by package path.
        companions = pathlib.Path("io.github.kodflow/projections/workflows")
        package = src.parent.parent
        for host in ("claude", "openai", "perplexity"):
            source = package / companions / f"{name}-{host}.md"
            if not source.is_file():
                continue
            if not source.resolve().is_relative_to(package.resolve()):
                raise ValueError(f"{source}: workflow companion leaves the package")
            target = dst / f"workflow-{host}.md"
            target.write_bytes(source.read_bytes())
            written.add(target)
            body = body.replace(f"../../{companions.as_posix()}/{source.name}", target.name)
        fm = {key: flat_names(value, full_names) if isinstance(value, str) else value for key, value in fm.items()}
        entry_text = render_skill(fm, flat_names(neutralise_entry(rewrite_skill_dir(body, installed)), full_names), name)
        (dst / "SKILL.md").write_text(entry_text, encoding="utf-8", newline="\n")
        written.add(dst / "SKILL.md")
        n_sk += 1
    for f in src.rglob("*"):
        if f.is_file() and f.name != "SKILL.md":
            tgt = dst / f.relative_to(src)
            tgt.parent.mkdir(parents=True, exist_ok=True)
            try: tgt.write_text(flat_names(neutralise(rewrite_skill_dir(f.read_text(encoding="utf-8"), installed)), full_names),
                                encoding="utf-8", newline="\n")
            except UnicodeDecodeError: tgt.write_bytes(f.read_bytes())
            if f.suffix == ".sh": tgt.chmod(0o755)
            written.add(tgt)

# ---- agents ---------------------------------------------------------------
n_ag = 0
portable_roles = set()
schemas = pathlib.Path(__file__).resolve().parents[1] / "schemas"
for package in sorted(ROOT.glob("plugins/*")):
    if not package.is_dir() or package.name in EXCLUDE_PLUGINS:
        continue
    declarations = package / "io.github.kodflow" / "roles"
    if not declarations.exists() and not declarations.is_symlink():
        continue
    from pluginlib.roles import load_roles

    for role in load_roles(package, schemas):
        target = agents_out / f"{role.id}.toml"
        if target in written:
            raise ValueError(f"duplicate portable role {role.id!r}")
        target.write_bytes(role.render_codex())
        written.add(target)
        portable_roles.add((package.name, role.id))
        n_ag += 1
for src in sorted(ROOT.glob("plugins/*/agents/*.md")):
    package_name = plugin_of(src)
    if package_name in EXCLUDE_PLUGINS or (package_name, src.stem) in portable_roles:
        continue
    fm, body = split(src.read_text(encoding="utf-8"))
    name = fm.get("name", src.stem)
    target = agents_out / f"{name}.toml"
    if target in written:
        raise ValueError(f"duplicate custom agent {name!r}")
    target.write_text(render_agent(fm, body, src.name), encoding="utf-8", newline="\n")
    written.add(target)
    n_ag += 1

# ---- prune ----------------------------------------------------------------
n_rm = 0
for out in (skills_out, agents_out):
    for f in sorted(out.rglob("*"), reverse=True):
        if f.is_file() and f not in written:
            f.unlink(); n_rm += 1
        elif f.is_dir() and not any(f.iterdir()):
            f.rmdir()

print(f"  codex/skills: {n_sk} · codex/agents: {n_ag}"
      + (f" · pruned: {n_rm}" if n_rm else ""))
