# kodflow-shell

`super-claude` sur le PATH plutôt qu'un alias, un sélecteur de sessions sur TAB, un ménage
qui supprime vraiment une session, et la status line installée sans rien télécharger à la main.

## Installation

```bash
claude plugin marketplace add kodflow/claude-marketplace
claude plugin install kodflow-shell@kodflow
```

Le hook `SessionStart` fait le reste au prochain lancement de `claude` : il copie ce que le
plugin embarque dans `~/.claude/kodflow-shell/`, lie `super-claude` et `claude-sessions` dans
`~/.local/bin`, et branche l'implémentation zsh (via `$ZSH_CUSTOM` quand oh-my-zsh est là, une
ligne marquée dans `.zshrc` sinon). Rien à retaper après une mise à jour du marketplace :
la même synchronisation se rejoue à chaque lancement. En une ligne, tout de suite, sans
attendre la prochaine session : `/shell install`.

Le même hook installe **`status-line`** s'il manque : il récupère la release qui correspond à
la plateforme, vérifie sa somme de contrôle, la pose dans `~/.local/bin` et renseigne
`statusLine` dans `settings.json`, avec `refreshInterval: 5` : l'hôte ne redessine sinon que
sur ses propres évènements, et cinq secondes suffisent à une ligne qui ne montre plus de
tâche. Sur une status line déjà à nous (par chemin ou par nom), il n'ajoute ce réglage que
s'il manque : un intervalle déjà là (choisi par l'utilisateur, ou posé par une installation
plus ancienne) est gardé.

macOS, Linux et Windows, en amd64 comme en arm64. Un shell Windows arrive ici par Git Bash,
MSYS2 ou Cygwin — qui annoncent leur propre noyau et non « Windows » — et récupère le `.exe` ;
WSL annonce Linux et prend le binaire Linux, ce qui est correct.

Deux choses qu'il ne fait pas, volontairement. Il ne réécrit jamais un `statusLine` déjà
configuré vers autre chose — c'est un choix, pas un défaut à corriger. Et il ne re-télécharge
pas à chaque lancement : le binaire consulte les releases lui-même une fois par heure et se
remplace, donc vérifier ici doublerait ce travail et cognerait l'API pour rien.

```bash
kodflow-statusline-setup --check       # ce qui est installé, et où pointe le réglage
kodflow-statusline-setup --force       # réinstaller par-dessus
kodflow-statusline-setup --uninstall   # retirer le binaire, et le réglage s'il est à nous
kodflow-statusline-setup --uninstall --check  # l'aperçu : rien n'est écrit ni supprimé
```

## Règles de permission

Le même hook lance `kodflow-permissions-setup`, qui fusionne `permissions.json` dans
`settings.json` (`$CLAUDE_CONFIG_DIR`, `~/.claude` par défaut). Il ajoute en fin de liste ce
qui manque dans `permissions.allow` et `autoMode.allow`, et rien d'autre : aucune règle
existante n'est retirée ni déplacée, aucune autre clé n'est touchée. L'écriture est atomique
(fichier temporaire puis renommage), une sauvegarde `settings.json.kodflow-bak.<horodatage>`
n'est faite que quand quelque chose change, et un JSON illisible ou l'absence de `jq` donne un
message sur stderr et le code 0, jamais un fichier abîmé.

Règles livrées, dans les deux listes :

- `mcp__github__merge_pull_request`
- `Bash(gh pr merge:*)`
- `Bash(git merge:*)`
- `Bash(hunt-ledger:*)`, `Bash(hunt-status:*)`, `Bash(hunt-queue:*)`, `Bash(hunt-forge:*)`,
  `Bash(hunt-git:*)`, `Bash(hunt-push:*)` — les scripts de `/hunt` (kodflow-workflow)
- `Bash(lourd:*)` — l'enveloppe des commandes lourdes de l'hôte, quand elle existe
- `Bash(codex exec -s read-only:*)` — la revue Codex de `/hunt`, en bac à sable lecture seule

Le classifieur du mode auto refuse sinon la fusion par l'outil MCP même quand `gh pr merge`
est permis. Les sous-agents ne fusionnent jamais : le hook de `kodflow-hooks` le garantit.
Les règles de `/hunt` ne contiennent aucun `git`, `curl` ou `gh` nu, mais elles ne sont
étroites que par le nom : `hunt-queue` et `lourd` exécutent la commande qu'on leur passe,
c'est leur rôle (file des travaux lourds). Une commande lancée à travers eux est donc permise
sans passer par le classifieur ; `/hunt` ne s'en sert que pour les commandes témoins et de
construction que le scope approuvé décrit. Pendant une chasse, `hunt-ledger rules --on` ajoute
au `.claude/settings.local.json` du projet, après accord sur le scope, `Bash(git push:*)`,
`Bash(git -C:*)` et `Bash(git -c:*)` en `deny`, et les règles `hunt-*` en `allow` quand elles y
manquent ; `rules --off` retire au teardown celles qu'il a ajoutées. Les `deny` portent sur
le texte de la commande : c'est un premier filtre, pas une barrière ; seul `hunt-push` est
censé pousser, et seulement après convergence.

```bash
kodflow-permissions-setup --check             # ce qui manque, sans rien écrire
kodflow-permissions-setup --uninstall --check # ce qui serait retiré, sans rien écrire
kodflow-permissions-setup --uninstall         # retire exactement ces règles des deux listes
KODFLOW_PERMISSIONS=off                       # coupe la fusion (hook compris)
```

`--uninstall` garde toute autre règle, dans son ordre, passe par le même lien symbolique, la
même sauvegarde et le même renommage atomique, et liste ce qu'il retire. Tant que le plugin
est installé, le hook remet les règles au lancement suivant : désinstaller le plugin ou poser
`KODFLOW_PERMISSIONS=off` d'abord.

La liste ne s'allonge que par PR sur `permissions.json`, jamais à la main sur une machine.

## Ce que ça donne

```
super-claude                  une session neuve ici
super-claude <TAB>            les sessions de ce dossier, puis celles des autres
super-claude <uuid>           reprend cette session, depuis son dossier d'origine
super-claude sessions [-a]    la liste, coloriée par âge
super-claude clean <niveau>   le ménage
super-claude rm <TAB>         supprime une session précise, choisie dans la liste
super-claude help             tout
```

TAB filtre sur les **mots du titre** autant que sur l'id : `super-claude wifi<TAB>` trouve la
session « Hotspot wifi 5 GHz ». Les titres viennent des enregistrements `ai-title` que Claude
Code écrit lui-même dans le transcript — ceux que `/resume` affiche — avec, à défaut, le
premier vrai prompt de la session.

Les suggestions grises de zsh ne proposent plus que des sessions **qui existent encore** : les
`--resume <uuid>` morts qui traînaient dans l'historique sont filtrés, et une stratégie
d'autosuggestion les remplace par une session réelle du dossier courant.

## Ménage

| Niveau | Ce qu'il vise |
|---|---|
| `red` | les rouges seulement, plus de 7 jours |
| `warn` | les jaunes et les rouges, plus de 72 heures |
| `green` | toutes |

`-a` étend à tous les dossiers, `-n` simule. Chaque suppression demande confirmation, Entrée
vaut oui, `a` accepte les suivantes, `q` arrête.

### Une session précise : `rm`

```
claude-sessions rm <id|préfixe>… [-y] [-n]     (alias : supprime, ou super-claude rm …)
```

`super-claude rm <TAB>` ouvre le même sélecteur que la reprise — « sessions ici » puis
« autres dossiers », filtré sur les mots du titre, l'id et le dossier — sans les ids déjà
saisis sur la ligne. Un préfixe d'id est résolu parmi les sessions de tous les dossiers ; un
préfixe ambigu est refusé avec la liste des candidats, un id inconnu bloque tout le lot.

```
$ claude-sessions rm 3f2a91c0
1 session(s) visée(s) — 4M

  3f2a91c0    9d      4M  ~/Projects/demo               Hotspot wifi 5 GHz
  supprimer ? [y/N] y

1 session(s) supprimée(s), 4M libéré(s).
```

Ici **Entrée vaut non**, à l'inverse de `clean` : une cible précise ne doit pas tomber sur
une touche de trop, et une entrée fermée (pas de terminal, `^D`) n'est jamais un oui. `-y`
supprime sans question, `-n` simule. La session dans laquelle Claude Code tourne est refusée :
Claude Code exporte son id à tout ce qu'il lance dans `CLAUDE_CODE_SESSION_ID`. Une session
écrite il y a moins de deux minutes est signalée — elle est peut-être ouverte dans un autre
terminal — et `-y` la laisse en place.

Une session n'est pas seulement son transcript : `projects/<slug>/<id>/` (les transcripts de
sous-agents, plusieurs dizaines de Mo), `session-env/<id>`, `file-history/<id>`,
`tasks/session-<id8>` et `teams/session-<id8>` portent le même id et partent avec elle.
`exports/` est laissé intact : ces fichiers-là ont été demandés explicitement.

## Réglages

| Variable | Défaut | Effet |
|---|---|---|
| `CLAUDE_SESSIONS_FRESH_H` | 72 | en dessous, la session est verte |
| `CLAUDE_SESSIONS_WARN_D` | 7 | en dessous, jaune ; au-delà, rouge |
| `CLAUDE_SESSIONS_ALL` | 1 | 0 retire le groupe « autres dossiers » de la complétion |
| `CLAUDE_SESSIONS_MAX` | 40 | sessions proposées pour le dossier courant |
| `CLAUDE_SESSIONS_ALL_MAX` | 40 | sessions proposées pour les autres dossiers |
| `CLAUDE_SESSIONS_ACTIVE_S` | 120 | `rm` signale une session écrite depuis moins de secondes |
| `SUPER_CLAUDE_MODEL` | `default` | modèle d'un lancement : `SUPER_CLAUDE_MODEL=opus super-claude` |
| `SUPER_CLAUDE_ACCOUNT` | — | impose un compte le temps d'une commande : `SUPER_CLAUDE_ACCOUNT=pro super-claude` |
| `NO_COLOR` | — | coupe les couleurs |

Les titres sont mis en cache dans `~/.cache/claude-sessions/`, invalidés par la date du
transcript : un TAB coûte ~45 ms à chaud, une frappe ~15 ms, même avec des transcripts de 10 Mo.

## Compte actif

`super-claude` démarre sur le compte choisi dans QuotaBar. L'app écrit le slug du compte actif
dans `~/.claude-usage/active` ; ses identifiants vivent dans `~/.claude-usage/<slug>/`. Si le
fichier existe, que le slug est valide (`[a-z0-9][a-z0-9._-]*`, sans `..`) et que le dossier existe,
`super-claude` exporte `CLAUDE_SECURESTORAGE_CONFIG_DIR` vers ce dossier : seul le trousseau change,
`CLAUDE_CONFIG_DIR` reste `~/.claude` (réglages, plugins, historique, mémoire). Une valeur déjà
exportée de `CLAUDE_SECURESTORAGE_CONFIG_DIR` l'emporte ; `SUPER_CLAUDE_ACCOUNT=<slug>` prime sur le
fichier. Un fichier absent n'est jamais une erreur ; invalide, il avertit sur stderr et le lancement continue.

## Tests

```bash
./plugins/kodflow-shell/tests/run.zsh        # permissions comprises
```

Le ménage supprime des choses : la suite couvre les seuils d'âge, la simulation, les deux
manières dont l'entrée peut se fermer (pipe sans terminal, `^D` sur un pty), Entrée qui vaut
oui, `a` refusé par défaut puis accepté, la liste exacte de ce qu'une suppression emporte —
et ce qu'elle épargne —, `rm` (id complet, préfixe, préfixe ambigu, id inconnu, Entrée et EOF
qui valent non, `-y`, `-n`, la session en cours et une session active épargnées), le plafond d'affichage qui ne doit pas limiter le ménage, et
l'installateur (`--check` qui n'écrit rien, un lien étranger qu'on n'arrache pas, un fichier
retiré en amont qui disparaît du miroir). Tout tourne dans un `HOME` et un dossier de
configuration jetables : la suite ne peut pas voir une vraie session, encore moins la supprimer.

## Désinstallation

```bash
claude-sessions --help          # ce que ça fait
P=$(jq -r '.plugins["kodflow-shell@kodflow"][0].installPath' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json")
"$P/bin/kodflow-shell-setup" --uninstall &&       # liens, copie et ligne de .zshrc
"$P/bin/kodflow-statusline-setup" --uninstall &&  # status line : binaire et réglage s'il est à nous
"$P/bin/kodflow-permissions-setup" --uninstall && # règles de permission livrées
claude plugin uninstall kodflow-shell@kodflow     # sans cela, le prochain lancement repose tout
```

Les commandes partent du plugin installé, pas de la copie : la première supprime la copie. Si
elle refuse (code 3, `HOME` et `CLAUDE_CONFIG_DIR` ne vont pas ensemble), les autres ne sont
pas lancées.

`/shell uninstall` enchaîne les trois, après avoir montré tout ce qui serait retiré et demandé,
puis donne la commande qui retire le plugin. Ce qui part : les liens, la copie dans
`<dossier de configuration>/kodflow-shell`, la ligne marquée de `.zshrc`, la status line et les
règles. Tant que le plugin est installé, le prochain lancement de Claude repose tout.

Les sessions Claude ne sont jamais touchées par la désinstallation.
