#!/bin/bash
# test_format.sh — lib/format.sh against stand-ins for prettier and goimports,
# so no formatter has to be installed: what is formatted, and what is left as
# it is.
cd "$(dirname "$0")" || exit 1
LIB=${KF_FORMAT_LIB:-$PWD/../hooks/scripts/lib/format.sh}
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }

# prettier: a configuration is a .prettierrc at or above the file, and
# .prettierignore is read in the working directory only, as the real one does.
mkdir -p "$T/bin"
cat > "$T/bin/prettier" <<'STUB'
#!/bin/bash
if [ "$1" = --find-config-path ]; then
    d=${2%/*}
    while [ -n "$d" ] && [ "$d" != "$KF_FIXTURES" ]; do
        [ -f "$d/.prettierrc" ] && exit 0
        d=${d%/*}
    done
    exit 1
fi
if [ -f .prettierignore ]; then
    while IFS= read -r line; do
        case "$2" in */"$line") exit 0 ;; esac
    done < .prettierignore
fi
echo formatted >> "$2"
STUB
printf '#!/bin/bash\necho formatted >> "$2"\n' > "$T/bin/goimports"
chmod +x "$T/bin/prettier" "$T/bin/goimports"
export PATH="$T/bin:$PATH" GIT_CEILING_DIRECTORIES=$T KF_FIXTURES=$T

for r in bare cfg mono; do git init -q "$T/$r"; done
mkdir -p "$T/cfg/sub" "$T/cfg/web/cache" "$T/mono/web" "$T/out"
echo 'cache/' > "$T/cfg/.gitignore"; echo '{}' > "$T/cfg/web/package.json"
echo '{}' > "$T/cfg/.prettierrc"; echo 'sub/ignore.js' > "$T/cfg/.prettierignore"
echo '{}' > "$T/mono/web/.prettierrc"; echo '{}' > "$T/mono/web/package.json"

# $1 intact|formatted, $2 the file under $T, $3 its content, $4 the case
check() {
    local f=$T/$2 got=intact
    printf '%s\n' "$3" > "$f"
    bash -c '. "$1"; hook_format "$2"' _ "$LIB" "$f"
    [ "$(cat "$f")" = "$3" ] || got=formatted
    if [ "$got" = "$1" ]; then ok "$4"; else bad "$4 ($got)"; fi
}

echo "-- what the formatter hook touches"
check intact    bare/a.js         'const a   = 1' "a repository with no prettier configuration is left as it is"
check intact    cfg/sub/ignore.js 'const a   = 1' "a file .prettierignore names is left as it is"
check intact    cfg/web/cache/a.js 'const a   = 1' "a file git ignores, under a nested package, is left as it is"
check intact    cfg/t.html        '<div>{{if .A}}x{{end}}</div>' "an HTML template is left as it is"
check intact    cfg/t.htm         '<div>{{ a }}</div>' "an .htm template is left as it is"
check intact    out/a.go          'package a' "a file outside any repository is left as it is"
check formatted cfg/a.js          'const a   = 1' "a configured repository is formatted"
check formatted cfg/page.html     '<p>x</p>' "an HTML file with no template is formatted"
check formatted mono/web/a.js     'const a   = 1' "a configuration in a subfolder (mono/web) counts"
check formatted bare/a.go         'package a' "the other formatters need no configuration"

# A Windows drive has no slash left to cut: the climbs must end there too.
ends() {   # $1 the case, $2.. a function of format.sh and its arguments
    local name=$1 pid i=0
    shift
    (cd "$T/out" && exec bash -c '. "$0"; "$@"' "$LIB" "$@" >/dev/null 2>&1) &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        i=$((i+1))
        [ "$i" -le 100 ] || { kill "$pid" 2>/dev/null; bad "$name"; return; }
        sleep 0.1
    done
    if wait "$pid"; then ok "$name"; else bad "$name"; fi
}
ends "the search for the project root ends on a C:/ path" hook_project_root C:/none/here
ends "the search for .prettierignore ends on a C:/ path" hook_prettier_dir C:/none/here/a.js C:/none

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
