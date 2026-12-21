---
name: shell
description: Install, verify or remove the shell integration this plugin ships — `super-claude`
  as a real command on PATH, the TAB session picker that only offers conversations that still
  exist, and `super-claude clean`. Reports what is wired, what drifted and what shadows what,
  then repairs it. The SessionStart hook already does this at every launch; this skill is for
  the first install, for a machine where the hook has not run yet, and for diagnosing.
when_to_use: Use right after installing kodflow-shell, on a machine where `super-claude` is not
  found or still resolves to an old alias, after changing shells, or to check what the plugin
  wired before removing it.
argument-hint: '[check|install|uninstall]'
model: inherit
effort: low
allowed-tools:
- Bash(${CLAUDE_PLUGIN_ROOT}/bin/kodflow-shell-setup:*)
- Bash(${CLAUDE_PLUGIN_ROOT}/bin/kodflow-statusline-setup:*)
- Bash(${CLAUDE_PLUGIN_ROOT}/bin/kodflow-permissions-setup:*)
- Bash(command -v:*)
- Bash(type:*)
- Bash(readlink:*)
- Bash(ls:*)
- Read(**/*)
---

# shell — the shell side of the harness

`kodflow-shell` puts five things on the system and keeps them in sync:

| Ce qui est posé | Où | Pourquoi là |
|---|---|---|
| `super-claude`, `claude-sessions` | liens dans `~/.local/bin` | déjà dans le PATH, donc aucune variable à modifier |
| l'implémentation zsh | `$ZSH_CUSTOM/kodflow-shell.zsh` (oh-my-zsh la source seule) sinon une ligne marquée dans `.zshrc` | complétion et autosuggestion vivent dans le shell interactif, pas dans un binaire |
| le contenu du plugin | copié dans `~/.claude/kodflow-shell/` | le plugin s'installe dans un chemin versionné qui disparaît à chaque update ; les liens pointent vers un chemin stable |
| la status line | `~/.local/bin/status-line` et `statusLine` dans `settings.json` | téléchargée une fois, se met à jour seule |
| des règles de permission | `permissions.allow` et `autoMode.allow` de `settings.json` | fusionnées à chaque lancement ; `KODFLOW_PERMISSIONS=off` les coupe |

Le hook `SessionStart` relance la synchronisation à chaque lancement de Claude : mettre à jour
le marketplace suffit à mettre à jour le shell, sans rien retaper.

## Marche à suivre

1. **`check`** (défaut si l'utilisateur demande un état) — lancer
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-shell-setup --check`,
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-statusline-setup --check` et
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-permissions-setup --check`, puis rapporter chaque
   ligne telle quelle, script par script. Ne rien modifier.
2. **`install`** — lancer `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-shell-setup`, puis
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-statusline-setup` et
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-permissions-setup`. Chaque script est idempotent :
   sur une machine déjà câblée il ne fait que comparer une somme de contrôle.
3. **`uninstall`** — d'abord l'aperçu, qui n'écrit rien :
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-shell-setup --uninstall --check`,
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-statusline-setup --uninstall --check` et
   `"${CLAUDE_PLUGIN_ROOT}"/bin/kodflow-permissions-setup --uninstall --check`. Montrer les
   trois sorties en entier (liens, copie, ligne de `.zshrc`, status line, règles) et
   **demander avant de retirer** : une règle que l'utilisateur voulait aussi à la main
   partirait avec les autres. Après accord, lancer les trois mêmes commandes, dans cet
   ordre, sans `--check` (les deux dernières sauvegardent `settings.json` en
   `settings.json.kodflow-bak.<horodatage>` avant de l'écrire). Dire que **les sessions
   Claude ne sont pas touchées** : les scripts ne retirent que leurs propres liens, leur
   copie, la status line si elle est à nous et les règles de `permissions.json`.
   Dire aussi que le hook `SessionStart` repose tout (liens, copie, ligne de `.zshrc`,
   status line, règles) au prochain lancement tant que le plugin est installé : pour un
   retrait durable, désinstaller le plugin. `KODFLOW_PERMISSIONS=off` ne coupe que les
   règles de permission.

## Ce qu'il faut vérifier et dire

- `type super-claude` doit répondre un chemin dans `~/.local/bin`, **pas** « is a shell function ».
  Une fonction du même nom masque la commande : le plugin livrerait des mises à jour que
  personne n'exécute. Le setup commente l'ancienne définition dans `~/.shell-functions.sh` et
  en garde une sauvegarde `.pre-kodflow-shell` — le dire quand ça arrive.
- `superclaude` (sans tiret) n'est plus posé. Une version antérieure le liait vers la même
  cible que `super-claude` : la synchronisation retire ce lien quand il pointe vers
  `~/.claude/kodflow-shell/` (`--check` affiche alors `à délier …/superclaude`). Un
  `superclaude` qui n'est pas à nous (fichier ou lien ailleurs) n'est jamais touché.
- Après un premier install, la complétion n'est active que dans un **nouveau** shell (`exec zsh`).
  Le dire au lieu de laisser croire que ça n'a pas marché.
- Si `~/.local/bin` n'est pas dans le PATH, le script le signale : c'est la seule chose que
  l'utilisateur doit corriger lui-même, dans son `.zshrc` ou `.profile`.

## Ce que l'intégration donne, une fois posée

```
super-claude                  session neuve ici
super-claude <TAB>            les sessions de ce dossier puis des autres, filtrées sur les
                              mots du titre autant que sur l'id, âge colorié
super-claude <uuid>           reprend — depuis le dossier d'origine de la session
super-claude sessions [-a]    la liste
super-claude clean red|warn|green [-a] [-n]
                              supprime les vieilles sessions, une confirmation par session
                              (Entrée = oui), avec tout ce qui est indexé sur leur id
super-claude rm <TAB> [-y] [-n]
                              supprime une session précise (id ou préfixe, plusieurs
                              acceptés), choisie dans le même sélecteur ; [y/N], Entrée
                              = non, la session en cours refusée
```

Les titres ne sont pas inventés : Claude Code écrit lui-même des enregistrements
`{"type":"ai-title"}` dans le transcript, et c'est ce que la liste affiche.
