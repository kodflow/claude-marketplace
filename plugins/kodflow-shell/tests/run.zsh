#!/usr/bin/env zsh
# run.zsh — tests for the destructive paths of claude-sessions and for the
# installer. Everything happens inside a throwaway CLAUDE_CONFIG_DIR and a
# throwaway HOME: the suite can never see, let alone delete, a real session.
#
#   ./tests/run.zsh            run everything
#   ./tests/run.zsh -v         echo each command's output
emulate -L zsh
setopt no_unset

ROOT=${0:A:h:h}

# Anything that can point the installer outside the sandbox is neutralised here,
# once, for the whole suite.
#
# HOME alone is not enough: kodflow-shell-setup resolves the oh-my-zsh custom
# directory as ${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}, so a ZSH_CUSTOM inherited
# from the developer's own shell wins over the fake HOME — and the suite then
# rewrites the real integration it was supposed to be isolated from. That is not
# hypothetical: it happened, and it left a symlink into a deleted sandbox where
# the working one had been, breaking every new terminal until it was repaired.
unset ZSH_CUSTOM ZSH ZDOTDIR 2>/dev/null
VERBOSE=0; [[ ${1:-} == -v ]] && VERBOSE=1
zmodload zsh/datetime
zmodload zsh/zpty

typeset -gi PASS=0 FAIL=0
# (( PASS++ )) returns the value BEFORE the increment: on the very first pass
# that is 0, i.e. a failure status, and `ok … || ko …` would then report the
# same assertion twice. Both helpers end on a true command.
ok()   { print -r -- "  ✓ $1"; (( PASS++ )); return 0 }
ko()   { print -r -- "  ✗ $1"; print -r -- "      $2"; (( FAIL++ )); return 0 }
is()   { [[ $2 == "$3" ]]  && ok "$1" || ko "$1" "attendu [$3], obtenu [$2]" }
has()  { [[ $2 == *"$3"* ]] && ok "$1" || ko "$1" "[$3] absent de [$2]" }
hasnt(){ [[ $2 != *"$3"* ]] && ok "$1" || ko "$1" "[$3] présent dans [$2]" }

# --- fixtures ---------------------------------------------------------------
# One sandbox per test: CLAUDE_CONFIG_DIR points into it, so the project slug,
# the session state and the cache all live under it.
# :A resolves the path the way the shell will report it from $PWD after a cd.
# Without it, macOS hands back a TMPDIR ending in a slash, mktemp doubles it,
# and the project slug the fixtures are written under ("…T--box-work") stops
# matching the one claude-sessions derives from $PWD ("…T-box-work") — so every
# fixture lands in a directory the program never reads.
SANDBOX=${$(mktemp -d "${TMPDIR:-/tmp}/kodflow-shell-tests.XXXXXX"):A}
trap 'rm -rf -- "$SANDBOX"' EXIT INT TERM

new_sandbox() {
  local box=$SANDBOX/$1
  mkdir -p $box/config $box/work
  print -r -- $box
}

# age_file <days> <file> — backdate a file.
#
# `touch -d "N days ago"` is GNU coreutils only: the BSD touch on macOS rejects
# that spelling, so every age-dependent test failed there. `touch -t` takes an
# absolute stamp both implementations understand.
#
# The local is named `file`, never `path`: in zsh `path` is tied to `PATH`, so
# assigning it would replace the command search path with this one filename and
# every external command after it would vanish.
age_file() {
  local days=$1 file=$2 when
  when=$(( EPOCHSECONDS - days * 86400 ))
  touch -t "$(strftime '%Y%m%d%H%M.%S' $when)" $file
}

# make_session <box> <id> <days old> [title]
make_session() {
  local box=$1 id=$2 days=$3 title=${4:-FIXTURE $2}
  local work=$box/work
  local pdir=$box/config/projects/${work//[^a-zA-Z0-9]/-}
  mkdir -p $pdir/$id/subagents $box/config/session-env/$id $box/config/file-history/$id
  mkdir -p $box/config/tasks/session-${id[1,8]} $box/config/teams/session-${id[1,8]}
  printf '{"type":"user","cwd":"%s","message":{"content":"bonjour"}}\n{"type":"ai-title","aiTitle":"%s"}\n' \
    "$work" "$title" > $pdir/$id.jsonl
  print -n "xxxxxxxxxx" > $pdir/$id/subagents/sub.jsonl
  age_file $days $pdir/$id.jsonl
  print -r -- $pdir
}

# run_setup <fakehome> [args...] — the installer, confined.
#
# Sets every variable it reads to somewhere inside the sandbox. ZSH_CUSTOM and
# ZDOTDIR especially: they are absolute paths that would otherwise survive the
# fake HOME and send the installer at the developer's own files.
run_setup() {
  local fh=$1; shift
  HOME=$fh CLAUDE_CONFIG_DIR=$fh/.claude ZSH_CUSTOM=$fh/.oh-my-zsh/custom \
    ZDOTDIR=$fh XDG_CACHE_HOME=$fh/cache \
    $ROOT/bin/kodflow-shell-setup "$@"
}

# run_cs <box> <stdin-mode: none|pty> <input> <args...>
# pty mode drives a real interactive zsh: [[ -t 0 ]] is true there, and what
# follows the input is a closed stream — exactly the case the EOF guards exist
# for. zpty -r takes a PATTERN, not a timeout, hence the sleeps.
run_cs() {
  local box=$1 mode=$2 input=$3; shift 3
  local out
  if [[ $mode == none ]]; then
    out=$(cd $box/work && CLAUDE_CONFIG_DIR=$box/config XDG_CACHE_HOME=$box/cache NO_COLOR=1 \
          $ROOT/bin/claude-sessions "$@" 2>&1 </dev/null) || true
  else
    zpty -b cs "TERM=dumb zsh -f"
    sleep 0.5
    zpty -w cs "cd $box/work"
    zpty -w cs "export CLAUDE_CONFIG_DIR=$box/config XDG_CACHE_HOME=$box/cache NO_COLOR=1"
    sleep 0.3
    zpty -w cs "$ROOT/bin/claude-sessions $*"
    sleep 1.5
    [[ -n $input ]] && zpty -w -n cs "$input"
    # Drain for a fixed time, not "until nothing is pending": zpty -r -t fails
    # as soon as the pty has no byte ready at that instant, so a loop on it
    # stopped after the first chunk (the PROMPT_SP line) and every pty
    # assertion saw only "%" — on macOS that was every run.
    local line acc=
    local -F end=$(( EPOCHREALTIME + 2 ))
    while (( EPOCHREALTIME < end )); do
      zpty -r -t cs line && acc+=$line || sleep 0.1
    done
    zpty -d cs 2>/dev/null || true
    out=${acc//$'\r'/}
  fi
  print -r -- "$out"
  (( VERBOSE )) && print -r -- "----- $* -----\n$out\n-----" >&2
  return 0
}

count_sessions() { print -r -- ${#${(f)"$(ls $1/*.jsonl 2>/dev/null)"}:#} }
n_jsonl() { local -a f=($1/*.jsonl(N)); print -r -- ${#f} }

# --- 1. seuils d'âge --------------------------------------------------------
print -r -- "seuils"
box=$(new_sandbox seuils)
source $ROOT/shell/claude-sessions.zsh
is "moins de 72 h = vert"   "$(_claude_sessions_level $(( EPOCHSECONDS - 3600 )))"      0
is "71 h = vert"            "$(_claude_sessions_level $(( EPOCHSECONDS - 71*3600 )))"   0
is "73 h = jaune"           "$(_claude_sessions_level $(( EPOCHSECONDS - 73*3600 )))"   1
is "6 j = jaune"            "$(_claude_sessions_level $(( EPOCHSECONDS - 6*86400 )))"   1
is "7 j = rouge"            "$(_claude_sessions_level $(( EPOCHSECONDS - 7*86400 )))"   2

# --- 2. sélection vide ------------------------------------------------------
# {1..${#a}} vaut "1 0" sur un tableau vide en zsh : l'itération fantôme
# passait des chemins vides à du, qui remontait jusqu'à la racine.
print -r -- "sélection vide"
box=$(new_sandbox vide)
start=$EPOCHSECONDS
out=$(run_cs $box none "" clean green)
has "annonce qu'il n'y a rien" "$out" "Rien à nettoyer"
(( EPOCHSECONDS - start < 10 )) && ok "ne parcourt pas le système de fichiers" \
  || ko "ne parcourt pas le système de fichiers" "a pris $(( EPOCHSECONDS - start )) s"

# --- 3. simulation ----------------------------------------------------------
print -r -- "simulation"
box=$(new_sandbox dryrun)
pdir=$(make_session $box aaaaaaa1-0000-0000-0000-000000000001 30)
out=$(run_cs $box none "" clean red -n)
has "annonce la simulation" "$out" "Simulation"
is  "ne supprime rien"      "$(n_jsonl $pdir)" 1

# --- 4. EOF sans terminal ---------------------------------------------------
print -r -- "EOF"
box=$(new_sandbox eof-pipe)
pdir=$(make_session $box aaaaaaa1-0000-0000-0000-000000000001 30)
out=$(run_cs $box none "" clean red)
has "abandonne sans terminal" "$out" "pas de terminal"
is  "ne supprime rien"        "$(n_jsonl $pdir)" 1

# --- 5. EOF sur un pty (personne ne tape) -----------------------------------
box=$(new_sandbox eof-pty)
pdir=$(make_session $box aaaaaaa1-0000-0000-0000-000000000001 30)
# ^D on a pty is exactly what a closed input looks like to read.
out=$(run_cs $box pty $'\004' clean red)
has "abandonne à la fermeture de l'entrée" "$out" "entrée fermée"
is  "ne supprime rien"                     "$(n_jsonl $pdir)" 1

# --- 6. Entrée vaut oui -----------------------------------------------------
print -r -- "confirmations"
box=$(new_sandbox enter)
pdir=$(make_session $box aaaaaaa1-0000-0000-0000-000000000001 30)
out=$(run_cs $box pty $'\n' clean red)
is "Entrée supprime" "$(n_jsonl $pdir)" 0

# --- 7. « a » refusé par défaut ---------------------------------------------
box=$(new_sandbox bulk-no)
pdir=$(make_session $box aaaaaaa1-0000-0000-0000-000000000001 30)
make_session $box aaaaaaa2-0000-0000-0000-000000000002 30 >/dev/null
make_session $box aaaaaaa3-0000-0000-0000-000000000003 30 >/dev/null
out=$(run_cs $box pty $'a\n\nn\nn\nn\n' clean red)
has "« a » pose une deuxième question" "$out" "sans redemander"
is  "réponse vide = non"               "$(n_jsonl $pdir)" 3

# --- 8. « a » accepté -------------------------------------------------------
box=$(new_sandbox bulk-yes)
pdir=$(make_session $box aaaaaaa1-0000-0000-0000-000000000001 30)
make_session $box aaaaaaa2-0000-0000-0000-000000000002 30 >/dev/null
make_session $box aaaaaaa3-0000-0000-0000-000000000003 30 >/dev/null
out=$(run_cs $box pty $'a\ny\n' clean red)
is "« a » + y supprime tout le reste" "$(n_jsonl $pdir)" 0

# --- 9. ce qu'une suppression emporte --------------------------------------
print -r -- "portée de la suppression"
box=$(new_sandbox portee)
id=aaaaaaa1-0000-0000-0000-000000000001
pdir=$(make_session $box $id 30)
mkdir -p $box/config/exports; print -n keep > $box/config/exports/$id-20260101T000000Z
out=$(run_cs $box pty $'\n' clean red)
for art in "projects/${pdir:t}/$id.jsonl" "projects/${pdir:t}/$id" "session-env/$id" \
           "file-history/$id" "tasks/session-${id[1,8]}" "teams/session-${id[1,8]}"; do
  [[ ! -e $box/config/$art ]] && ok "supprime $art" || ko "supprime $art" "encore présent"
done
[[ -e $box/config/exports/$id-20260101T000000Z ]] && ok "épargne exports/" || ko "épargne exports/" "supprimé"

# --- 10. au-delà du plafond d'affichage -------------------------------------
# Les sélecteurs n'offrent que les 40 plus récentes ; le ménage doit voir tout,
# sinon clean épargne exactement les plus vieilles.
print -r -- "plafond"
box=$(new_sandbox plafond)
for i in {1..45}; do
  make_session $box "aaaa$(printf '%04d' $i)-0000-0000-0000-000000000001" 30 >/dev/null
done
pdir=$box/config/projects/${${box}//[^a-zA-Z0-9]/-}-work
out=$(run_cs $box none "" clean red -n)
has "les 45 sont vues" "$out" "45 session(s)"

# --- 11. les chargeurs n'écrivent rien sur la sortie standard ---------------
# Tout ce qu'ils impriment atterrit dans la ligne de commande quand la
# complétion les appelle. Un `local` répété suffit à salir l'écran.
print -r -- "silence des chargeurs"
box=$(new_sandbox silence)
# Au moins DEUX dossiers étrangers : la fuite ne commence qu'à la deuxième
# exécution du `local`, donc un seul dossier ne prouverait rien.
integer n=0
for d in $box/work $box/work-a $box/work-b $box/work-c; do
  (( n++ )); mkdir -p $d
  pdir=$box/config/projects/${d//[^a-zA-Z0-9]/-}
  mkdir -p $pdir
  printf '{"type":"user","cwd":"%s"}\n{"type":"ai-title","aiTitle":"T%d"}\n' "$d" $n \
    > $pdir/aaaaaaa$n-0000-0000-0000-00000000000$n.jsonl
done
noise=$(
  cd $box/work
  CLAUDE_CONFIG_DIR=$box/config XDG_CACHE_HOME=$box/cache zsh -f -c "
    source $ROOT/shell/claude-sessions.zsh
    _claude_sessions_load
    _claude_sessions_load_foreign
  " 2>/dev/null
)
is "aucune fuite sur la sortie" "$noise" ""

# --- 12. installateur : --check ne modifie rien -----------------------------
print -r -- "installateur"
box=$(new_sandbox setup)
fakehome=$box/home; mkdir -p $fakehome
run_setup $fakehome --quiet >/dev/null 2>&1 || true
[[ -L $fakehome/.local/bin/super-claude ]] && ok "installe le lien" || ko "installe le lien" "absent"
[[ ! -e $fakehome/.local/bin/superclaude && ! -L $fakehome/.local/bin/superclaude ]] \
  && ok "ne crée plus superclaude" || ko "ne crée plus superclaude" "créé"
out=$(run_setup $fakehome --check 2>&1)
[[ $out != *"/.local/bin/superclaude"* ]] && ok "--check ne réclame plus superclaude" \
  || ko "--check ne réclame plus superclaude" "$out"
out=$(run_setup $fakehome --check --uninstall 2>&1)
[[ -L $fakehome/.local/bin/super-claude ]] && ok "--check --uninstall ne supprime rien" \
  || ko "--check --uninstall ne supprime rien" "le lien a disparu"

# --- 13. désinstallation : ne touche pas au lien d'un autre -----------------
ln -sfn /bin/true $fakehome/.local/bin/claude-sessions
out=$(run_setup $fakehome --uninstall 2>&1)
[[ -L $fakehome/.local/bin/claude-sessions ]] && ok "épargne un lien étranger" \
  || ko "épargne un lien étranger" "supprimé"
[[ ! -e $fakehome/.local/bin/super-claude ]] && ok "retire son propre lien" \
  || ko "retire son propre lien" "encore là"

# --- 13b. superclaude : l'ancien lien sans tiret est retiré par la synchro ---
# Une version antérieure le posait sans qu'on le demande ; la synchro du
# SessionStart l'enlève là où il pointe chez nous, et seulement là.
box=$(new_sandbox sc-own)
fakehome=$box/home; mkdir -p $fakehome
run_setup $fakehome --quiet >/dev/null 2>&1 || true
ln -sfn $fakehome/.claude/kodflow-shell/bin/super-claude $fakehome/.local/bin/superclaude
out=$(run_setup $fakehome --check 2>&1)
[[ $out == *"à délier $fakehome/.local/bin/superclaude"* && -L $fakehome/.local/bin/superclaude ]] \
  && ok "--check annonce le retrait de notre superclaude sans y toucher" \
  || ko "--check annonce le retrait de notre superclaude sans y toucher" "$out"
run_setup $fakehome --quiet >/dev/null 2>&1 || true
[[ ! -e $fakehome/.local/bin/superclaude && ! -L $fakehome/.local/bin/superclaude ]] \
  && ok "la synchro retire un superclaude à nous" || ko "la synchro retire un superclaude à nous" "encore là"
[[ -L $fakehome/.local/bin/super-claude ]] && ok "super-claude reste en place" \
  || ko "super-claude reste en place" "absent"

box=$(new_sandbox sc-foreign)
fakehome=$box/home; mkdir -p $fakehome/.local/bin
ln -sfn /bin/true $fakehome/.local/bin/superclaude
out=$(run_setup $fakehome 2>&1)
is "la synchro épargne un superclaude étranger" "$(readlink $fakehome/.local/bin/superclaude)" "/bin/true"
[[ $out != *"/.local/bin/superclaude"* ]] && ok "la synchro tait un superclaude étranger" \
  || ko "la synchro tait un superclaude étranger" "$out"
ln -sfn "$fakehome/.claude/kodflow-shell/../x" $fakehome/.local/bin/superclaude
out=$(run_setup $fakehome 2>&1)
is "la synchro épargne un superclaude qui sort du miroir par .." \
  "$(readlink $fakehome/.local/bin/superclaude)" "$fakehome/.claude/kodflow-shell/../x"
[[ $out != *"/.local/bin/superclaude"* ]] && ok "la synchro tait un superclaude qui sort par .." \
  || ko "la synchro tait un superclaude qui sort par .." "$out"
ln -sfn /bin/true $fakehome/.local/bin/superclaude
run_setup $fakehome --uninstall >/dev/null 2>&1
is "la désinstallation épargne un superclaude étranger" "$(readlink $fakehome/.local/bin/superclaude)" "/bin/true"

# --- 13b. sans liens symboliques : un lanceur remplace le lien --------------
# `ln` copie le fichier, comme sous Git Bash sans symlinks natifs.
box=$(new_sandbox nolink)
fakehome=$box/home; mkdir -p $fakehome $box/shim
print -r -- '#!/bin/sh
for a in "$@"; do case "$a" in -*) ;; *) if [ -z "$s" ]; then s=$a; else d=$a; fi ;; esac; done
cp "$s" "$d"' > $box/shim/ln
chmod +x $box/shim/ln
shimsrc=$box/shim
PATH=$box/shim:$PATH run_setup $fakehome --quiet >/dev/null 2>&1 || true
l=$fakehome/.local/bin/super-claude
[[ -f $l && ! -L $l ]] && [[ $(sed -n 2p $l) == "# kodflow-shell launcher → $fakehome/.claude/kodflow-shell/bin/super-claude" ]] \
  && ok "écrit un lanceur quand ln copie" || ko "écrit un lanceur quand ln copie" "$(cat $l 2>&1 | head -3)"
out=$(PATH=$box/shim:$PATH run_setup $fakehome --check 2>&1)
[[ $out == *"ok      $l"* ]] && ok "reconnaît son lanceur" || ko "reconnaît son lanceur" "$out"
# copie octet pour octet du miroir : remplaçable ; fichier étranger : épargné
cp "$fakehome/.claude/kodflow-shell/bin/super-claude" "$l"
PATH=$box/shim:$PATH run_setup $fakehome --quiet >/dev/null 2>&1 || true
[[ $(sed -n 2p $l) == "# kodflow-shell launcher →"* ]] && ok "remplace une copie du miroir" || ko "remplace une copie du miroir" "non remplacée"
print -r -- 'mien' > $l
out=$(PATH=$box/shim:$PATH run_setup $fakehome 2>&1)
[[ $(cat $l) == mien && $out == *"laissé tel quel"* ]] && ok "épargne un fichier étranger" || ko "épargne un fichier étranger" "$out"
rm -f $l
PATH=$box/shim:$PATH run_setup $fakehome --quiet >/dev/null 2>&1 || true
run_setup $fakehome --uninstall >/dev/null 2>&1
[[ ! -e $l ]] && ok "la désinstallation retire le lanceur" || ko "la désinstallation retire le lanceur" "présent"

# Cible contenant un $ littéral : le lanceur doit l'exécuter tel quel.
box=$(new_sandbox dollar)
fakehome=$box/home; mkdir -p "$fakehome" "$box/shim"; cp "$shimsrc/ln" "$box/shim/ln"
fakehome=$fakehome/'h$d"q'\'x; mkdir -p "$fakehome"
PATH=$box/shim:$PATH run_setup "$fakehome" --quiet >/dev/null 2>&1 || true
l=$fakehome/.local/bin/super-claude
print -r -- $'#!/bin/sh\necho LANCE' > "$fakehome/.claude/kodflow-shell/bin/super-claude"
[[ $("$l" 2>&1) == LANCE ]] && ok "lanceur : cible avec \$, \" et ' exécutée telle quelle" \
  || ko "lanceur : cible avec \$, \" et '" "$("$l" 2>&1 | head -2)"
[[ -z $(ls "$fakehome/.local/bin" | command grep kodflow) ]] && ok "aucun fichier temporaire laissé" \
  || ko "aucun fichier temporaire laissé" "$(ls "$fakehome/.local/bin")"

# Deux CLAUDE_CONFIG_DIR sur un même HOME : désinstaller B n'ôte pas le lanceur de A.
box=$(new_sandbox twocfg)
fakehome=$box/home; mkdir -p "$fakehome" "$box/shim"; cp "$shimsrc/ln" "$box/shim/ln"
for cfg in A B; do
  PATH=$box/shim:$PATH HOME=$fakehome CLAUDE_CONFIG_DIR=$fakehome/$cfg ZSH_CUSTOM=$fakehome/.oh-my-zsh/custom \
    ZDOTDIR=$fakehome XDG_CACHE_HOME=$fakehome/cache $ROOT/bin/kodflow-shell-setup --quiet >/dev/null 2>&1 || true
done
# B a repris le nom : le lanceur pointe maintenant vers B ; on le remet sur A.
PATH=$box/shim:$PATH HOME=$fakehome CLAUDE_CONFIG_DIR=$fakehome/A ZSH_CUSTOM=$fakehome/.oh-my-zsh/custom \
  ZDOTDIR=$fakehome XDG_CACHE_HOME=$fakehome/cache $ROOT/bin/kodflow-shell-setup --quiet >/dev/null 2>&1 || true
HOME=$fakehome CLAUDE_CONFIG_DIR=$fakehome/B ZSH_CUSTOM=$fakehome/.oh-my-zsh/custom \
  ZDOTDIR=$fakehome XDG_CACHE_HOME=$fakehome/cache $ROOT/bin/kodflow-shell-setup --uninstall >/dev/null 2>&1 || true
[[ $(sed -n 2p "$fakehome/.local/bin/super-claude") == *"$fakehome/A/kodflow-shell/bin/super-claude" ]] \
  && ok "désinstaller B épargne le lanceur de A" || ko "désinstaller B épargne le lanceur de A" "$(ls "$fakehome/.local/bin")"

# Lien ancien impossible à remplacer : pas de « lié », pas de lanceur par-dessus.
box=$(new_sandbox rolink)
fakehome=$box/home; mkdir -p "$fakehome/.local/bin"
ln -s /bin/true "$fakehome/.local/bin/super-claude"
chmod a-w "$fakehome/.local/bin"
out=$(run_setup "$fakehome" 2>&1)
chmod u+w "$fakehome/.local/bin"
[[ $EUID -eq 0 ]] || { [[ $out != *"lié     $fakehome/.local/bin/super-claude"* && -L $fakehome/.local/bin/super-claude ]] \
  && ok "dossier non inscriptible : échec signalé, lien intact" || ko "dossier non inscriptible : échec signalé" "$out"; }

# --- 13c. désinstallation : destination affichée, HOME et dossier désassortis -
box=$(new_sandbox mixed)
fakehome=$box/home; mkdir -p $fakehome
run_setup $fakehome --quiet >/dev/null 2>&1 || true
out=$(run_setup $fakehome --check 2>&1)
is "--check : la destination est la première ligne" "${out%%$'\n'*}" "destination : $fakehome/.claude/kodflow-shell"
# autre HOME, dossier de configuration réel (hors de ce HOME) : refus, rien supprimé
otherhome=$box/other; mkdir -p $otherhome
out=$(HOME=$otherhome CLAUDE_CONFIG_DIR=$fakehome/.claude ZSH_CUSTOM=$otherhome/omz ZDOTDIR=$otherhome \
  $ROOT/bin/kodflow-shell-setup --uninstall 2>&1); rc=$?
is "--uninstall : HOME et dossier désassortis, code 3" "$rc" "3"
has "--uninstall : le dit" "$out" "HOME et CLAUDE_CONFIG_DIR vont-ils ensemble ?"
[[ -d $fakehome/.claude/kodflow-shell ]] && ok "--uninstall désassorti : la copie reste" || ko "--uninstall désassorti : la copie reste" "supprimée"
# les deux autres scripts, lancés à la main dans le même environnement : même refus
mkdir -p $otherhome/.local/bin; print '#!/bin/sh' > $otherhome/.local/bin/status-line; chmod +x $otherhome/.local/bin/status-line
print '{"statusLine":{"type":"command","command":"status-line"},"permissions":{"allow":["Bash(gh pr merge:*)"]}}' > $fakehome/.claude/settings.json
before=$(cksum < $fakehome/.claude/settings.json)
mixed() { local h=$1 s=$2; shift 2
  HOME=$h CLAUDE_CONFIG_DIR=$fakehome/.claude PATH=$h/.local/bin:$PATH $ROOT/bin/kodflow-$s-setup --uninstall "$@" 2>&1; }
for s in statusline permissions; do
  out=$(mixed $otherhome $s --check); rc=$?
  is "$s --uninstall --check désassorti : code 0" "$rc" "0"
  has "$s --uninstall --check désassorti : le dit" "$out" "HOME et CLAUDE_CONFIG_DIR vont-ils ensemble ?"
  out=$(mixed $otherhome $s); rc=$?
  is "$s --uninstall désassorti : code 3" "$rc" "3"
  has "$s --uninstall désassorti : le dit" "$out" "HOME et CLAUDE_CONFIG_DIR vont-ils ensemble ?"
  is "$s --uninstall désassorti : settings.json intact" "$(cksum < $fakehome/.claude/settings.json)" "$before"
done
[[ -x $otherhome/.local/bin/status-line ]] && ok "statusline --uninstall désassorti : binaire gardé" || ko "statusline --uninstall désassorti : binaire gardé" "supprimé"
# dossier de configuration hors de HOME, mais relié (lien, puis lanceur) : on continue
ln -s $fakehome/.claude/kodflow-shell/bin/super-claude $otherhome/.local/bin/super-claude
mixed $otherhome permissions >/dev/null; is "permissions --uninstall : dossier hors de HOME, relié, code 0" "$?" "0"
rm -f $otherhome/.local/bin/super-claude
print -r -- "#!/bin/sh
# kodflow-shell launcher → $fakehome/.claude/kodflow-shell/bin/super-claude" > $otherhome/.local/bin/super-claude
mixed $otherhome statusline >/dev/null; is "statusline --uninstall : dossier hors de HOME, lanceur, code 0" "$?" "0"
# un lien relatif part du dossier qui le contient, pas du dossier courant
blocks=$(for s in shell statusline permissions; do sed -n '/^leads_into() (/,/^)/p' $ROOT/bin/kodflow-$s-setup | cksum; done | sort -u)
[[ $blocks != *$'\n'* && $blocks != "4294967295 0" ]] && ok "leads_into : le même bloc dans les trois scripts" || ko "leads_into : le même bloc dans les trois scripts" "$blocks"
rel=../../../home/.claude/kodflow-shell/bin/super-claude
for s in statusline permissions; do
  ln -sfn $rel $otherhome/.local/bin/super-claude
  mixed $otherhome $s >/dev/null; is "$s --uninstall : lien relatif vers la copie, code 0" "$?" "0"
  ln -sfn ../../elsewhere/kodflow-shell/bin/super-claude $otherhome/.local/bin/super-claude
  mixed $otherhome $s >/dev/null; is "$s --uninstall : lien relatif vers ailleurs, code 3" "$?" "3"
  ln -sfn $fakehome/.claude/kodflow-shell/../super-claude $otherhome/.local/bin/super-claude
  mixed $otherhome $s >/dev/null; is "$s --uninstall : lien qui ressort de la copie, code 3" "$?" "3"
done
relhome=$box/rel; mkdir -p $relhome/home/.local/bin $relhome/config/kodflow-shell/bin
print '#!/bin/sh' > $relhome/config/kodflow-shell/bin/super-claude
ln -s ../../../config/kodflow-shell/bin/super-claude $relhome/home/.local/bin/super-claude
out=$(cd / && HOME=$relhome/home CLAUDE_CONFIG_DIR=$relhome/config ZSH_CUSTOM=$relhome/omz ZDOTDIR=$relhome/home \
  $ROOT/bin/kodflow-shell-setup --uninstall 2>&1); rc=$?
is "shell --uninstall : lien relatif vers la copie, code 0" "$rc" "0"
[[ ! -L $relhome/home/.local/bin/super-claude && ! -d $relhome/config/kodflow-shell ]] && ok "shell --uninstall : lien relatif retiré avec la copie" || ko "shell --uninstall : lien relatif retiré avec la copie" "$out"
rm -f $fakehome/.claude/settings.json*
# deuxième dossier de configuration sous le même HOME, sans lien : on continue
mkdir -p $fakehome/B/kodflow-shell/bin; : > $fakehome/B/kodflow-shell/.stamp
HOME=$fakehome CLAUDE_CONFIG_DIR=$fakehome/B ZSH_CUSTOM=$fakehome/omz ZDOTDIR=$fakehome \
  $ROOT/bin/kodflow-shell-setup --uninstall >/dev/null 2>&1; rc=$?
is "--uninstall : second dossier sous le même HOME, code 0" "$rc" "0"
[[ ! -d $fakehome/B/kodflow-shell ]] && ok "--uninstall : second dossier supprimé" || ko "--uninstall : second dossier supprimé" "encore là"
# --check : un lien dont la cible a disparu n'est pas « ok »
rm -rf $fakehome/.claude/kodflow-shell
out=$(run_setup $fakehome --check 2>&1)
hasnt "--check : lien cassé non déclaré ok" "$out" "ok      $fakehome/.local/bin/super-claude"
# un fichier de la copie disparu ou changé, .stamp en place : la copie est refaite
run_setup $fakehome --quiet >/dev/null 2>&1 || true
rm -f $fakehome/.claude/kodflow-shell/bin/super-claude
print -r -- '# x' >> $fakehome/.claude/kodflow-shell/shell/claude-sessions.zsh
has "--check : copie incomplète annoncée" "$(run_setup $fakehome --check 2>&1)" "à resynchroniser"
run_setup $fakehome --quiet >/dev/null 2>&1 || true
[[ -x $fakehome/.local/bin/super-claude ]] && ok "install : fichier manquant de la copie reposé" || ko "install : fichier manquant de la copie reposé" "absent"
has "--check : à jour ensuite" "$(run_setup $fakehome --check 2>&1)" "à jour"
cmp -s $ROOT/shell/claude-sessions.zsh $fakehome/.claude/kodflow-shell/shell/claude-sessions.zsh \
  && ok "install : fichier changé de la copie reposé" || ko "install : fichier changé de la copie reposé" "différent"

# --- 13d. .zshrc lien symbolique : reste un lien --------------------------------
box=$(new_sandbox zshlink)
fakehome=$box/home; mkdir -p $fakehome/dot
print -r -- 'export A=1' > $fakehome/dot/zshrc
ln -s dot/zshrc $fakehome/.zshrc
run_setup $fakehome --quiet >/dev/null 2>&1 || true
run_setup $fakehome --uninstall >/dev/null 2>&1 || true
[[ -L $fakehome/.zshrc ]] && ok "--uninstall : .zshrc reste un lien" || ko "--uninstall : .zshrc reste un lien" "fichier ordinaire"
is "--uninstall : ligne retirée à travers le lien" "$(<$fakehome/dot/zshrc)" "export A=1"
# A .zshrc that holds our line only: nothing is left to keep, it still goes.
run_setup $fakehome >/dev/null 2>&1 || true
ours=$(grep kodflow-shell $fakehome/dot/zshrc)
print -r -- "$ours" > $fakehome/dot/zshrc
run_setup $fakehome --uninstall >/dev/null 2>&1 || true
is "--uninstall : un .zshrc fait de notre seule ligne est vidé" "$(<$fakehome/dot/zshrc)" ""
print -r -- '[ -r ~/.zsh/claude-sessions.zsh ] && source ~/.zsh/claude-sessions.zsh' >> $fakehome/dot/zshrc
run_setup $fakehome --quiet >/dev/null 2>&1 || true
[[ -L $fakehome/.zshrc ]] && ok "migration : .zshrc reste un lien" || ko "migration : .zshrc reste un lien" "fichier ordinaire"
hasnt "migration : ancienne ligne retirée à travers le lien" "$(<$fakehome/dot/zshrc)" ".zsh/claude-sessions.zsh"

# --- 13d bis. .zshrc : ce qui ne fait que nommer nos lignes est à l'utilisateur --
box=$(new_sandbox zshmine)
fakehome=$box/home; mkdir -p $fakehome
mine=$'# kodflow-shell aliases of mine\n\nalias sc=super-claude # kodflow-shell\n# source ~/.zsh/claude-sessions.zsh\nalias ed="vim ~/.zsh/claude-sessions.zsh"\n# my prompt'
print -r -- $mine > $fakehome/.zshrc; cp $fakehome/.zshrc $box/before
print -r -- $'# Claude sessions\n[ -r ~/.zsh/claude-sessions.zsh ] && source ~/.zsh/claude-sessions.zsh' >> $fakehome/.zshrc
out=$(run_setup $fakehome 2>&1)
has "install : une ligne à soi marquée kodflow-shell n'empêche pas la nôtre" "$out" "écrit   $fakehome/.zshrc"
has "migration : l'ancienne ligne part" "$out" "retiré  ancienne ligne"
run_setup $fakehome --uninstall >/dev/null 2>&1 || true
cmp -s $box/before $fakehome/.zshrc && ok "install, migration, --uninstall : les lignes de l'utilisateur restent" \
  || ko "install, migration, --uninstall : les lignes de l'utilisateur restent" "$(<$fakehome/.zshrc)"
hasnt "--uninstall --check : rien à nettoyer dans ses lignes" "$(run_setup $fakehome --uninstall --check 2>&1)" "à nettoyer"
# notre ligne mise en commentaire : l'utilisateur n'en veut pas, elle n'est pas réécrite
run_setup $fakehome >/dev/null 2>&1 || true
awk '/shell\/claude-sessions[.]zsh/ { print "#" $0; next } /^# kodflow-shell — / { next } { print }' $fakehome/.zshrc > $box/off
cp $box/off $fakehome/.zshrc
has "install : notre ligne en commentaire compte comme présente" "$(run_setup $fakehome 2>&1)" "ok      $fakehome/.zshrc"
cmp -s $box/off $fakehome/.zshrc && ok "install : .zshrc intact quand la ligne est en commentaire" || ko "install : .zshrc intact quand la ligne est en commentaire" "$(<$fakehome/.zshrc)"

# un alias, une phrase ou une copie de travail qui nomme notre fichier : pas une installation
f=$fakehome/.claude/kodflow-shell/shell/claude-sessions.zsh
for line in "alias edit_sessions='vim $f'" "alias load='source $f'" "# the sessions come from $f" "# source $f by hand after an update"; do
  print -r -- $line > $fakehome/.zshrc
  has "install : écrite malgré « $line »" "$(run_setup $fakehome 2>&1)" "écrit   $fakehome/.zshrc"
done
# changée ou mise en commentaire, notre ligne reste comptée
for line in "source $f" "  . \"$f\"  # mine" "# source \"$f\"" "#[ -r \"$f\" ] && source \"$f\" # kodflow-shell" \
    "if [ -r '$f' ]; then source '$f'; fi" "[[ -r $f ]] && source $f || true" 'source "$HOME/My Files/kodflow-shell/shell/claude-sessions.zsh"'; do
  print -r -- $line > $fakehome/.zshrc
  has "install : présente avec « $line »" "$(run_setup $fakehome 2>&1)" "ok      $fakehome/.zshrc"
  is "install : .zshrc intact avec « $line »" "$(<$fakehome/.zshrc)" "$line"
done
# l'ancienne ligne, chemin entre guillemets avec une espace
for line in 'source "/srv/Jane Doe/.zsh/claude-sessions.zsh"' "source '/srv/Jane Doe/.zsh/claude-sessions.zsh'" \
    '[ -r "/srv/Jane Doe/.zsh/claude-sessions.zsh" ] && source "/srv/Jane Doe/.zsh/claude-sessions.zsh"' 'source "$HOME"/.zsh/claude-sessions.zsh'; do
  print -r -- $line > $fakehome/.zshrc
  run_setup $fakehome >/dev/null 2>&1 || true
  hasnt "migration : partie, « $line »" "$(<$fakehome/.zshrc)" ".zsh/claude-sessions.zsh"
done
# des tabulations valent des espaces : en retrait, après source, autour de &&
for line in $'\tsource ~/.zsh/claude-sessions.zsh' $'source\t~/.zsh/claude-sessions.zsh' $'  \t.\t"/srv/Jane Doe/.zsh/claude-sessions.zsh"\t# old' \
    $'[\t-r\t~/.zsh/claude-sessions.zsh\t]\t&&\tsource\t~/.zsh/claude-sessions.zsh\t'; do
  print -r -- $line > $fakehome/.zshrc
  run_setup $fakehome >/dev/null 2>&1 || true
  hasnt "migration : partie, « ${(V)line} »" "$(<$fakehome/.zshrc)" ".zsh/claude-sessions.zsh"
done
for line in $'\tsource\t'"$f" $'if\t[ -r '"$f"$' ]\t&&\t:;\tthen\tsource\t'"$f; fi"; do
  print -r -- $line > $fakehome/.zshrc
  has "install : présente avec « ${(V)line} »" "$(run_setup $fakehome 2>&1)" "ok      $fakehome/.zshrc"
done
print -r -- $'\t[\t-r "'"$f"$'" ]\t&&\tsource\t"'"$f"$'"\t# kodflow-shell\t' > $fakehome/.zshrc
run_setup $fakehome --uninstall >/dev/null 2>&1 || true
is "--uninstall : notre ligne retouchée avec des tabulations part" "$(<$fakehome/.zshrc)" ""
print -r -- $mine > $fakehome/.zshrc
print -r -- '# source "/srv/Jane Doe/.zsh/claude-sessions.zsh"
alias ed2="vim \"/srv/Jane Doe/.zsh/claude-sessions.zsh\""' >> $fakehome/.zshrc
cp $fakehome/.zshrc $box/before
run_setup $fakehome >/dev/null 2>&1 || true; run_setup $fakehome --uninstall >/dev/null 2>&1 || true
cmp -s $box/before $fakehome/.zshrc && ok "migration : un exemple et un alias avec une espace restent" || ko "migration : un exemple et un alias avec une espace restent" "$(<$fakehome/.zshrc)"

# --- 13e. .zshrc : octet pour octet après un cycle, lecture seule comprise ------
# cmp, because $(<file) would drop the trailing newlines this looks for.
for shell in sh bash; do
  box=$(new_sandbox zshro-$shell)
  fakehome=$box/home; mkdir -p $fakehome
  setup_with() { HOME=$fakehome CLAUDE_CONFIG_DIR=$fakehome/.claude ZSH_CUSTOM=$fakehome/omz ZDOTDIR=$fakehome \
    XDG_CACHE_HOME=$fakehome/cache $shell $ROOT/bin/kodflow-shell-setup "$@" 2>&1; }
  print -r -- $'export A=1\n\n\nexport B=2\n' > $fakehome/.zshrc
  cp $fakehome/.zshrc $box/before
  setup_with >/dev/null; setup_with --uninstall >/dev/null
  setup_with >/dev/null; chmod 400 $fakehome/.zshrc
  out=$(setup_with --uninstall)
  has "$shell, .zshrc en lecture seule : nettoyé" "$out" "nettoyé"
  cmp -s $box/before $fakehome/.zshrc && ok "$shell : .zshrc rendu octet pour octet" \
    || ko "$shell : .zshrc rendu octet pour octet" "$(od -c $fakehome/.zshrc | tail -5)"
  has "$shell : mode du .zshrc gardé" "$(ls -l $fakehome/.zshrc)" "-r--------"
  chmod 600 $fakehome/.zshrc
  setup_with >/dev/null
  print -r -- 'source ~/.zsh/claude-sessions.zsh' >> $fakehome/.zshrc
  chmod 400 $fakehome/.zshrc
  out=$(setup_with)
  has "$shell, migration en lecture seule : le dit" "$out" "retiré  ancienne ligne"
  hasnt "$shell, migration en lecture seule : ligne retirée" "$(<$fakehome/.zshrc)" ".zsh/claude-sessions.zsh"
  # Folder not writable: the line stays, and the script says so.
  if [[ $EUID -ne 0 ]]; then
    chmod u+w $fakehome/.zshrc; print -r -- 'source ~/.zsh/claude-sessions.zsh' >> $fakehome/.zshrc
    chmod a-w $fakehome
    out=$(setup_with)
    has "$shell, migration impossible : le dit" "$out" "ancienne ligne non retirée"
    hasnt "$shell, migration impossible : pas de « retiré »" "$out" "retiré  ancienne"
    out=$(setup_with --uninstall)
    has "$shell, retrait impossible : le dit" "$out" "ligne non retirée"
    chmod u+w $fakehome
  fi
done

# --- 14. mise à jour : un fichier retiré en amont disparaît -----------------
box=$(new_sandbox stale)
fakehome=$box/home; mkdir -p $fakehome
run_setup $fakehome --quiet >/dev/null 2>&1 || true
print -n 'obsolete' > $fakehome/.claude/kodflow-shell/bin/vieux-outil
print -n 'x' >> $fakehome/.claude/kodflow-shell/.stamp     # force la resynchro
run_setup $fakehome --quiet >/dev/null 2>&1 || true
[[ ! -e $fakehome/.claude/kodflow-shell/bin/vieux-outil ]] && ok "purge un fichier qui n'est plus livré" \
  || ko "purge un fichier qui n'est plus livré" "encore présent"

# --- 15. status line : câblage de settings.json -----------------------------
# Le binaire est déjà là (exécutable factice) : aucun téléchargement, seul le
# câblage de settings.json est exercé.
print -r -- "status line"
run_sl() {
  local fh=$1; shift
  # une commande par nom doit se résoudre vers le binaire du bac à sable
  HOME=$fh CLAUDE_CONFIG_DIR=$fh/.claude PATH=${SL_PATH:-$fh/.local/bin:$PATH} \
    $ROOT/bin/kodflow-statusline-setup --quiet "$@"
}
box=$(new_sandbox statusline)
fakehome=$box/home; mkdir -p $fakehome/.local/bin $fakehome/.claude
print '#!/bin/sh' > $fakehome/.local/bin/status-line; chmod +x $fakehome/.local/bin/status-line
sl=$fakehome/.claude/settings.json

print '{}' > $sl
run_sl $fakehome >/dev/null 2>&1 || true
is "configure la commande" "$(jq -r .statusLine.command $sl)" "$fakehome/.local/bin/status-line"
is "rafraîchit toutes les 5 secondes à l'installation" "$(jq -r .statusLine.refreshInterval $sl)" "5"

print '{"statusLine":{"type":"command","command":"status-line"}}' > $sl
run_sl $fakehome >/dev/null 2>&1 || true
is "ajoute le rafraîchissement à une commande par nom" "$(jq -r .statusLine.refreshInterval $sl)" "5"
is "garde la commande par nom" "$(jq -r .statusLine.command $sl)" "status-line"

print '{"statusLine":{"type":"command","command":"status-line","refreshInterval":1}}' > $sl
run_sl $fakehome >/dev/null 2>&1 || true
is "garde un intervalle déjà là (1 s d'une installation plus ancienne)" "$(jq -r .statusLine.refreshInterval $sl)" "1"

print '{"statusLine":{"type":"command","command":"/opt/autre"}}' > $sl
run_sl $fakehome >/dev/null 2>&1 || true
is "ne touche pas une status line étrangère" "$(jq -c .statusLine $sl)" '{"type":"command","command":"/opt/autre"}'

# --uninstall --check : un aperçu, rien n'est écrit ni supprimé
print '{"statusLine":{"type":"command","command":"'$fakehome'/.local/bin/status-line"},"model":"opus"}' > $sl
before=$(cksum < $sl)
out=$(HOME=$fakehome CLAUDE_CONFIG_DIR=$fakehome/.claude $ROOT/bin/kodflow-statusline-setup --uninstall --check 2>&1); rc=$?
is "--uninstall --check : code 0" "$rc" "0"
has "--uninstall --check : annonce le réglage" "$out" "à retirer : statusLine de settings.json"
has "--uninstall --check : annonce le binaire" "$out" "à supprimer : $fakehome/.local/bin/status-line"
is "--uninstall --check : settings.json intact" "$(cksum < $sl)" "$before"
[[ -x $fakehome/.local/bin/status-line ]] && ok "--uninstall --check : binaire gardé" || ko "--uninstall --check : binaire gardé" "supprimé"
run_sl $fakehome --uninstall >/dev/null 2>&1
[[ ! -e $fakehome/.local/bin/status-line ]] && is "--uninstall : réglage retiré, autre clé gardée" "$(jq -c . $sl)" '{"model":"opus"}' \
  || ko "--uninstall : binaire supprimé" "encore présent"
is "--uninstall : sauvegarde de settings.json" "$(jq -r .statusLine.command $fakehome/.claude/settings.json.kodflow-bak.*(om[1]))" "$fakehome/.local/bin/status-line"

# commande par nom : la nôtre aussi, pour l'aperçu comme pour le retrait
print '#!/bin/sh' > $fakehome/.local/bin/status-line; chmod +x $fakehome/.local/bin/status-line
print '{"statusLine":{"type":"command","command":"status-line"},"model":"opus"}' > $sl
out=$(run_sl $fakehome --uninstall --check 2>&1)
has "--uninstall --check : annonce le réglage posé par nom" "$out" "à retirer : statusLine de settings.json"
run_sl $fakehome --uninstall >/dev/null 2>&1
is "--uninstall : réglage par nom retiré" "$(jq -c . $sl)" '{"model":"opus"}'

# un nom que PATH résout vers un autre fichier est à un autre programme
print '#!/bin/sh' > $fakehome/.local/bin/status-line; chmod +x $fakehome/.local/bin/status-line
mkdir -p $box/autre; print '#!/bin/sh' > $box/autre/status-line; chmod +x $box/autre/status-line
theirs='{"statusLine":{"type":"command","command":"status-line"},"model":"opus"}'
print -r -- $theirs > $sl
SL_PATH=$box/autre:$fakehome/.local/bin:$PATH
run_sl $fakehome >/dev/null 2>&1
is "nom résolu ailleurs : la pose n'y touche pas" "$(jq -c . $sl)" "$theirs"
out=$(run_sl $fakehome --uninstall --check 2>&1)
[[ $out != *"à retirer"* ]] && ok "nom résolu ailleurs : l'aperçu ne l'annonce pas" || ko "nom résolu ailleurs : l'aperçu ne l'annonce pas" "$out"
run_sl $fakehome --uninstall >/dev/null 2>&1
is "nom résolu ailleurs : le retrait le garde" "$(jq -c . $sl)" "$theirs"

# un nom que PATH ne résout pas, ou résout vers notre binaire par un lien, est le nôtre
sans=(); for d in $path; do [[ -e $d/status-line ]] || sans+=($d); done
mkdir -p $box/lien; ln -s $fakehome/.local/bin/status-line $box/lien/status-line
for cas in "nom introuvable:${(j.:.)sans}" "nom lié à notre binaire:$box/lien:$PATH"; do
  print '#!/bin/sh' > $fakehome/.local/bin/status-line; chmod +x $fakehome/.local/bin/status-line
  print -r -- $theirs > $sl
  SL_PATH=${cas#*:}
  has "${cas%%:*} : l'aperçu l'annonce" "$(run_sl $fakehome --uninstall --check 2>&1)" "à retirer : statusLine de settings.json"
  run_sl $fakehome --uninstall >/dev/null 2>&1
  is "${cas%%:*} : le retrait l'enlève" "$(jq -c . $sl)" '{"model":"opus"}'
done
unset SL_PATH
rm -f -- $sl $fakehome/.claude/settings.json.kodflow-bak.*(N)

# lien symbolique (dotfiles) : le lien reste un lien, au retrait comme à la pose
mkdir -p $fakehome/dot; rm -f $sl; ln -s ../dot/s.json $sl
print '#!/bin/sh' > $fakehome/.local/bin/status-line; chmod +x $fakehome/.local/bin/status-line
print '{"model":"opus"}' > $fakehome/dot/s.json; chmod 644 $fakehome/dot/s.json
run_sl $fakehome >/dev/null 2>&1
[[ -L $sl ]] && ok "pose : settings.json reste un lien" || ko "pose : settings.json reste un lien" "fichier ordinaire"
is "pose : écrit à travers le lien" "$(jq -r .statusLine.command $fakehome/dot/s.json)" "$fakehome/.local/bin/status-line"
run_sl $fakehome --uninstall >/dev/null 2>&1
[[ -L $sl ]] && ok "--uninstall : settings.json reste un lien" || ko "--uninstall : settings.json reste un lien" "fichier ordinaire"
is "--uninstall : écrit à travers le lien" "$(jq -c . $fakehome/dot/s.json)" '{"model":"opus"}'
[[ $(ls -l $fakehome/dot/s.json) == -rw-r--r--* ]] && ok "--uninstall : mode du fichier gardé" || ko "--uninstall : mode du fichier gardé" "$(ls -l $fakehome/dot/s.json)"
is "retrait : une sauvegarde par écriture, à côté du vrai fichier" "$(ls $fakehome/dot | grep -c 's.json.kodflow-bak')" "2"
is "retrait : aucun temporaire laissé" "$(ls -A $fakehome/dot | grep -c '^.settings.kodflow')" "0"
rm -f $sl

# un fichier que la pose vient de créer n'a rien à sauvegarder
rm -f -- $fakehome/.claude/settings.json*(N)
print '#!/bin/sh' > $fakehome/.local/bin/status-line; chmod +x $fakehome/.local/bin/status-line
run_sl $fakehome >/dev/null 2>&1
is "settings absent : créé, sans sauvegarde" "$(jq -r .statusLine.refreshInterval $sl) $(ls $fakehome/.claude | grep -c kodflow-bak)" "5 0"

# --help n'imprime que l'en-tête
for s in statusline permissions; do
  [[ "$($ROOT/bin/kodflow-$s-setup --help)" != *"set -u"* ]] && ok "$s --help : le texte seul" || ko "$s --help : le texte seul" "ligne de code"
done

# --- 16. règles de permission : fusion dans settings.json -------------------
print -r -- "permissions"
run_pm() {
  local fh=$1; shift
  HOME=$fh CLAUDE_CONFIG_DIR=$fh/.claude $ROOT/bin/kodflow-permissions-setup "$@"
}
box=$(new_sandbox permissions)
fh=$box/home; mkdir -p $fh/.claude
st=$fh/.claude/settings.json
want=$(jq -c .permissions.allow $ROOT/permissions.json)
nbak() { print -r -- $(ls $fh/.claude | grep -c 'settings.json.kodflow-bak') }

run_pm $fh --quiet >/dev/null 2>&1; rc=$?
is "settings absent : code 0" "$rc" "0"
is "settings absent : permissions.allow créé" "$(jq -c .permissions.allow $st)" "$want"
is "settings absent : autoMode.allow créé" "$(jq -c .autoMode.allow $st)" "$want"
is "settings absent : pas de sauvegarde" "$(nbak)" "0"

print '{"model":"opus"}' > $st
run_pm $fh --quiet >/dev/null 2>&1
is "sans permissions : règles ajoutées" "$(jq -c .permissions.allow $st)" "$want"
is "sans permissions : sauvegarde faite" "$(nbak)" "1"
is "sans permissions : autre clé intacte" "$(jq -r .model $st)" "opus"

rm -f -- $fh/.claude/settings.json.kodflow-bak.*(N)
before=$(cksum < $st)
run_pm $fh --quiet >/dev/null 2>&1
is "règles déjà présentes : fichier inchangé" "$(cksum < $st)" "$before"
is "règles déjà présentes : pas de sauvegarde" "$(nbak)" "0"

print '{"permissions":{"allow":["Bash(ls:*)","Bash(git merge:*)"],"deny":["Bash(rm:*)"],"defaultMode":"auto"},"env":{"A":"1"},"autoMode":{"allow":["Z"],"soft_deny":["Y"]}}' > $st
run_pm $fh --quiet >/dev/null 2>&1
is "fusion : ordre existant gardé, manquantes en fin" "$(jq -c .permissions.allow $st)" "$(jq -c '["Bash(ls:*)","Bash(git merge:*)"] + (.permissions.allow - ["Bash(git merge:*)"])' $ROOT/permissions.json)"
is "fusion : autoMode.allow complété" "$(jq -c .autoMode.allow $st)" "$(jq -c '["Z"] + .autoMode.allow' $ROOT/permissions.json)"
is "fusion : deny intact" "$(jq -c .permissions.deny $st)" '["Bash(rm:*)"]'
is "fusion : defaultMode intact" "$(jq -r .permissions.defaultMode $st)" "auto"
is "fusion : env intact" "$(jq -c .env $st)" '{"A":"1"}'
is "fusion : soft_deny intact" "$(jq -c .autoMode.soft_deny $st)" '["Y"]'

after=$(cksum < $st); nb=$(nbak)
run_pm $fh --quiet >/dev/null 2>&1
is "idempotence : second passage sans effet" "$(cksum < $st)" "$after"
is "idempotence : pas de seconde sauvegarde" "$(nbak)" "$nb"

print '{"permissions":{"allow":["Bash(ls:*)"]}}' > $st
before=$(cksum < $st); nb=$(nbak)
out=$(run_pm $fh --check 2>&1); rc=$?
is "--check : code 0" "$rc" "0"
has "--check : rapporte le manque" "$out" "Bash(gh pr merge:*)"
is "--check : rien écrit" "$(cksum < $st)" "$before"
is "--check : pas de sauvegarde" "$(nbak)" "$nb"

print '{ pas du json' > $st
before=$(cksum < $st); nb=$(nbak)
err=$(run_pm $fh --quiet 2>&1 >/dev/null); rc=$?
is "JSON invalide : code 0" "$rc" "0"
is "JSON invalide : fichier intact" "$(cksum < $st)" "$before"
is "JSON invalide : pas de sauvegarde" "$(nbak)" "$nb"
has "JSON invalide : message sur stderr" "$err" "illisible"
is "JSON invalide : aucun temporaire laissé" "$(ls -A $fh/.claude | grep -c '^.settings.kodflow')" "0"

print '{"permissions":{"allow":"pas une liste"}}' > $st
before=$(cksum < $st)
run_pm $fh --quiet >/dev/null 2>&1; rc=$?
is "forme inattendue : code 0, fichier intact" "$rc $(cksum < $st)" "0 $before"

print '{}' > $st
KODFLOW_PERMISSIONS=off run_pm $fh --quiet >/dev/null 2>&1
is "KODFLOW_PERMISSIONS=off : rien écrit" "$(cat $st)" "{}"

# --uninstall : retire exactement les règles livrées, rien d'autre
print '{"permissions":{"allow":["Bash(ls:*)","Bash(git merge:*)","Bash(gh pr merge:*)","Bash(zz:*)"],"deny":["Bash(rm:*)"]},"env":{"A":"1"},"autoMode":{"allow":["Z","Bash(lourd:*)"],"soft_deny":["Y"]}}' > $st
before=$(cksum < $st); nb=$(nbak)
out=$(run_pm $fh --uninstall --check 2>&1); rc=$?
is "--uninstall --check : code 0" "$rc" "0"
has "--uninstall --check : liste ce qui partirait" "$out" "Bash(gh pr merge:*)"
is "--uninstall --check : rien écrit" "$(cksum < $st)" "$before"
is "--uninstall --check : pas de sauvegarde" "$(nbak)" "$nb"
rm -f -- $fh/.claude/settings.json.kodflow-bak.*(N); nb=0
run_pm $fh --uninstall --quiet >/dev/null 2>&1; rc=$?
is "--uninstall : code 0" "$rc" "0"
is "--uninstall : permissions.allow, autres règles et ordre gardés" "$(jq -c .permissions.allow $st)" '["Bash(ls:*)","Bash(zz:*)"]'
is "--uninstall : autoMode.allow nettoyé" "$(jq -c .autoMode.allow $st)" '["Z"]'
is "--uninstall : deny, env, soft_deny intacts" "$(jq -c '[.permissions.deny,.env,.autoMode.soft_deny]' $st)" '[["Bash(rm:*)"],{"A":"1"},["Y"]]'
is "--uninstall : sauvegarde faite" "$(nbak)" "$((nb + 1))"
after=$(cksum < $st); nb=$(nbak)
run_pm $fh --uninstall --quiet >/dev/null 2>&1
is "--uninstall : second passage sans effet ni sauvegarde" "$(cksum < $st) $(nbak)" "$after $nb"
KODFLOW_PERMISSIONS=off run_pm $fh --uninstall --quiet >/dev/null 2>&1; rc=$?
is "--uninstall : fonctionne avec KODFLOW_PERMISSIONS=off" "$rc" "0"

# sans jq : dire que les règles sont restées
mkdir -p $fh/nojq; for c in sh dirname uname; do ln -sf $(command -v $c) $fh/nojq/$c; done
err=$(PATH=$fh/nojq run_pm $fh --uninstall 2>&1)
has "--uninstall sans jq : le dit" "$err" "règles non retirées"

# lien symbolique (dotfiles) : le lien reste un lien
mkdir -p $fh/dot
print '{"permissions":{"allow":["Bash(git merge:*)","Bash(ls:*)"]}}' > $fh/dot/settings.json
rm -f $st; ln -s $fh/dot/settings.json $st
run_pm $fh --uninstall --quiet >/dev/null 2>&1
[[ -L $st ]] && ok "--uninstall : settings.json reste un lien" || ko "--uninstall : settings.json reste un lien" "fichier ordinaire"
is "--uninstall : écrit à travers le lien" "$(jq -c .permissions.allow $fh/dot/settings.json)" '["Bash(ls:*)"]'
rm -f $st

# --- 17. rm : une session précise -------------------------------------------
# Défaut NON, à l'inverse de clean : un id tapé ou choisi sur TAB est une cible
# précise, une Entrée de trop ne doit pas la détruire. La suite elle-même
# tourne souvent dans Claude Code : l'id de la session hôte ne doit pas fuiter.
print -r -- "rm"
unset CLAUDE_CODE_SESSION_ID
id1=aaaaaaa1-0000-0000-0000-000000000001
id2=aaaaaaa2-0000-0000-0000-000000000002
id3=bbbbbbb3-0000-0000-0000-000000000003

box=$(new_sandbox rm-full)
pdir=$(make_session $box $id1 30)
make_session $box $id2 30 >/dev/null
out=$(run_cs $box pty $'y\n' rm $id1)
[[ ! -e $pdir/$id1.jsonl && -e $pdir/$id2.jsonl ]] && ok "id complet + y : celle-là seulement" \
  || ko "id complet + y : celle-là seulement" "$(ls $pdir)"
has "rapport final" "$out" "1 session(s) supprimée(s)"
has "affiche le titre" "$out" "FIXTURE $id1"

box=$(new_sandbox rm-prefix)
pdir=$(make_session $box $id1 30)
make_session $box $id2 30 >/dev/null
out=$(run_cs $box pty $'y\n' rm aaaaaaa1)
[[ ! -e $pdir/$id1.jsonl && -e $pdir/$id2.jsonl ]] && ok "préfixe non ambigu résolu" \
  || ko "préfixe non ambigu résolu" "$(ls $pdir)"

box=$(new_sandbox rm-ambig)
pdir=$(make_session $box $id1 30)
make_session $box $id2 30 >/dev/null
out=$(run_cs $box none "" rm aaaa -y)
has "préfixe ambigu refusé" "$out" "ambigu"
has "liste les candidats (1)" "$out" "$id1"
has "liste les candidats (2)" "$out" "$id2"
is  "préfixe ambigu : rien supprimé" "$(n_jsonl $pdir)" 2

box=$(new_sandbox rm-unknown)
pdir=$(make_session $box $id1 30)
out=$(run_cs $box none "" rm $id1 cccccccc -y)
has "id inconnu signalé" "$out" "aucune session « cccccccc »"
is  "un id inconnu bloque tout le lot" "$(n_jsonl $pdir)" 1
out=$(run_cs $box none "" rm 'x;rm' -y)
has "argument qui n'est pas un id refusé" "$out" "n'est pas un id"

box=$(new_sandbox rm-default)
pdir=$(make_session $box $id1 30)
out=$(run_cs $box pty $'\n' rm $id1)
has "Entrée = non" "$out" "gardée"
is  "Entrée ne supprime pas" "$(n_jsonl $pdir)" 1
out=$(run_cs $box pty $'\004' rm $id1)
has "EOF sur pty : abandon" "$out" "entrée fermée"
is  "EOF sur pty : rien supprimé" "$(n_jsonl $pdir)" 1
out=$(run_cs $box none "" rm $id1)
has "sans terminal : abandon" "$out" "pas de terminal"
is  "sans terminal : rien supprimé" "$(n_jsonl $pdir)" 1

box=$(new_sandbox rm-dry)
pdir=$(make_session $box $id1 30)
out=$(run_cs $box none "" rm $id1 -n)
has "-n annonce la simulation" "$out" "Simulation"
is  "-n ne supprime rien" "$(n_jsonl $pdir)" 1

box=$(new_sandbox rm-yes)
pdir=$(make_session $box $id1 30)
mkdir -p $box/config/exports; print -n keep > $box/config/exports/$id1-20260101T000000Z
out=$(run_cs $box none "" rm $id1 -y)
has "-y supprime sans question" "$out" "1 session(s) supprimée(s)"
for art in "projects/${pdir:t}/$id1.jsonl" "projects/${pdir:t}/$id1" "session-env/$id1" \
           "file-history/$id1" "tasks/session-${id1[1,8]}" "teams/session-${id1[1,8]}"; do
  [[ ! -e $box/config/$art ]] && ok "rm emporte $art" || ko "rm emporte $art" "encore présent"
done
[[ -e $box/config/exports/$id1-20260101T000000Z ]] && ok "rm épargne exports/" || ko "rm épargne exports/" "supprimé"

# Une session d'un autre dossier se résout depuis ici.
box=$(new_sandbox rm-foreign)
mkdir -p $box/elsewhere
fpdir=$box/config/projects/${${box}//[^a-zA-Z0-9]/-}-elsewhere
mkdir -p $fpdir
printf '{"type":"user","cwd":"%s"}\n{"type":"ai-title","aiTitle":"ailleurs"}\n' $box/elsewhere > $fpdir/$id3.jsonl
age_file 30 $fpdir/$id3.jsonl
out=$(run_cs $box none "" rm bbbbbbb3 -y)
[[ ! -e $fpdir/$id3.jsonl ]] && ok "résout dans les autres dossiers" || ko "résout dans les autres dossiers" "$out"

# Garde-fous : la session en cours, et une session écrite à l'instant.
box=$(new_sandbox rm-current)
pdir=$(make_session $box $id1 30)
out=$(export CLAUDE_CODE_SESSION_ID=$id1; run_cs $box none "" rm $id1 -y)
has "session en cours refusée" "$out" "session en cours"
is  "session en cours intacte" "$(n_jsonl $pdir)" 1

box=$(new_sandbox rm-recent)
pdir=$(make_session $box $id1 0)
out=$(run_cs $box none "" rm $id1 -y)
has "session récente signalée" "$out" "peut-être ouverte"
is  "session récente épargnée par -y" "$(n_jsonl $pdir)" 1

# super-claude route le verbe vers claude-sessions.
box=$(new_sandbox rm-super)
pdir=$(make_session $box $id1 30)
out=$(cd $box/work && CLAUDE_CONFIG_DIR=$box/config XDG_CACHE_HOME=$box/cache NO_COLOR=1 \
      $ROOT/bin/super-claude supprime $id1 -y 2>&1 </dev/null) || true
is "super-claude supprime → claude-sessions rm" "$(n_jsonl $pdir)" 0

# Complétion : les ids déjà sur la ligne ne sont plus proposés.
_cs_ids=($id1 $id2 $id3) _cs_titles=(a b c) _cs_ages=(1d 1d 1d)
_cs_dirs=(d d d) _cs_mtimes=(1 2 3) _cs_pdirs=(p p p)
_claude_sessions_drop $id1 bbbbbbb3
is "complétion : ids saisis retirés" "${_cs_ids[*]}" "$id2"
is "complétion : colonnes alignées" "${_cs_titles[*]}" "b"
_cs_ids=($id1 $id2) _cs_titles=(a b) _cs_ages=(1d 1d) _cs_dirs=(d d) _cs_mtimes=(1 2) _cs_pdirs=(p p)
_claude_sessions_drop aaaa
is "complétion : un préfixe court ne retire rien" "${#_cs_ids}" "2"

# --- 18. compte actif : CLAUDE_SECURESTORAGE_CONFIG_DIR -------------------
# Un faux `claude` en tête du PATH imprime la variable : on voit ce que
# super-claude lui transmet, sans jamais lancer le vrai.
print -r -- "compte actif"
box=$(new_sandbox account)
fh=$box/home; mkdir -p $fh/.claude-usage/pro $fh/.claude-usage/perso $box/fakebin
print '#!/bin/sh\nprintf "%s|%s" "${CLAUDE_SECURESTORAGE_CONFIG_DIR-UNSET}" "$CLAUDE_CONFIG_DIR"' > $box/fakebin/claude
chmod +x $box/fakebin/claude
# run_acct <stdout|stderr> [VAR=valeur…] — super-claude confiné, sans les variables du développeur.
run_acct() {
  local what=$1; shift
  if [[ $what == stdout ]]; then
    env -u CLAUDE_SECURESTORAGE_CONFIG_DIR -u SUPER_CLAUDE_ACCOUNT -u CLAUDE_CONFIG_DIR \
      HOME=$fh PATH=$box/fakebin:$PATH "$@" $ROOT/bin/super-claude 2>/dev/null </dev/null
  else
    env -u CLAUDE_SECURESTORAGE_CONFIG_DIR -u SUPER_CLAUDE_ACCOUNT -u CLAUDE_CONFIG_DIR \
      HOME=$fh PATH=$box/fakebin:$PATH "$@" $ROOT/bin/super-claude 2>&1 >/dev/null </dev/null
  fi
}
act=$fh/.claude-usage/active

out=$(run_acct stdout)
is "fichier absent : variable non définie" "$out" "UNSET|$fh/.claude"
is "fichier absent : silence sur stderr" "$(run_acct stderr)" ""

print pro > $act
is "slug valide : trousseau du compte" "$(run_acct stdout)" "$fh/.claude-usage/pro|$fh/.claude"
print "perso\n" > $act
is "slug valide, ligne vide en plus" "$(run_acct stdout)" "$fh/.claude-usage/perso|$fh/.claude"

for bad in '../x' 'a/b' 'Pro' '-pro' '.pro' 'a..b' ''; do
  print -r -- "$bad" > $act
  is "slug invalide [$bad] : rien d'exporté" "$(run_acct stdout)" "UNSET|$fh/.claude"
  has "slug invalide [$bad] : avertit" "$(run_acct stderr)" "invalide"
done

print absent > $act
is "dossier manquant : rien d'exporté" "$(run_acct stdout)" "UNSET|$fh/.claude"
has "dossier manquant : avertit" "$(run_acct stderr)" "introuvable"

print pro > $act
is "variable déjà définie : elle l'emporte" \
  "$(run_acct stdout CLAUDE_SECURESTORAGE_CONFIG_DIR=/explicite)" "/explicite|$fh/.claude"

is "variable exportée vide : conservée, compte actif ignoré" \
  "$(run_acct stdout CLAUDE_SECURESTORAGE_CONFIG_DIR=)" "|$fh/.claude"

is "SUPER_CLAUDE_ACCOUNT prime sur le fichier" \
  "$(run_acct stdout SUPER_CLAUDE_ACCOUNT=perso)" "$fh/.claude-usage/perso|$fh/.claude"
rm -f $act
is "SUPER_CLAUDE_ACCOUNT sans fichier" \
  "$(run_acct stdout SUPER_CLAUDE_ACCOUNT=perso)" "$fh/.claude-usage/perso|$fh/.claude"
is "SUPER_CLAUDE_ACCOUNT invalide : rien d'exporté" \
  "$(run_acct stdout SUPER_CLAUDE_ACCOUNT=../pro)" "UNSET|$fh/.claude"
is "SUPER_CLAUDE_ACCOUNT : la variable explicite l'emporte encore" \
  "$(run_acct stdout SUPER_CLAUDE_ACCOUNT=perso CLAUDE_SECURESTORAGE_CONFIG_DIR=/explicite)" "/explicite|$fh/.claude"

# --- bilan ------------------------------------------------------------------
print -r -- ""
print -r -- "$PASS réussis, $FAIL échoués"
(( FAIL == 0 ))
