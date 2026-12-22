# /ktn — installing the binary

Read this only when `binary.path` is null or `ktn-linter upgrade` failed. The
release recipe also lives in `lint.ts` of kodflow-hooks (`/lint-setup`); that one
always installs into `~/.local/bin`. A change to one is a reason to look at the
other.

`ktn-linter` and `ktn-hook` (the client its command hooks run) ship in the same
archive and must sit side by side. `kodflow/ktn` is the public mirror of the
releases; the source repository is private. A dev build is never replaced.

```bash
case "$(uname -s)" in Linux) GOOS=linux ;; Darwin) GOOS=darwin ;; *) echo "unsupported OS"; exit 1 ;; esac
case "$(uname -m)" in x86_64|amd64) GOARCH=amd64 ;; aarch64|arm64) GOARCH=arm64 ;; *) echo "unsupported arch"; exit 1 ;; esac

# The directory of an existing ktn-linter (symlinks followed), else the first
# writable one of ~/.local/bin and ~/bin that is on PATH, else ~/.local/bin.
target=""
if p=$(command -v ktn-linter 2>/dev/null); then
    while [ -L "$p" ]; do
        t=$(readlink "$p")
        case "$t" in /*) p=$t ;; *) p=$(dirname "$p")/$t ;; esac
    done
    target=$(dirname "$p")
fi
if [ -z "$target" ]; then
    for d in "$HOME/.local/bin" "$HOME/bin"; do
        case ":$PATH:" in *":$d:"*) ;; *) continue ;; esac
        mkdir -p "$d" 2>/dev/null && [ -w "$d" ] && { target=$d; break; }
    done
    if [ -z "$target" ] && mkdir -p "$HOME/.local/bin" 2>/dev/null && [ -w "$HOME/.local/bin" ]; then
        target=$HOME/.local/bin
        echo "$target is not on PATH: add it, or ktn-linter will not be found"
    fi
fi
[ -n "$target" ] || { echo "no writable install directory"; exit 1; }

tag=$(curl -fsSL https://api.github.com/repos/kodflow/ktn/releases/latest | jq -r .tag_name)
asset="ktn-linter_${GOOS}_${GOARCH}.tar.gz"
base="https://github.com/kodflow/ktn/releases/download/$tag"
work=$(mktemp -d)
curl -fsSL "$base/$asset" -o "$work/$asset"
curl -fsSL "$base/checksums.txt" -o "$work/checksums.txt"

# Refuse an archive whose sha256 is not the one checksums.txt gives for it
want=$(awk -v a="$asset" '$2 == a {print $1}' "$work/checksums.txt")
if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum "$work/$asset" | awk '{print $1}')
else got=$(shasum -a 256 "$work/$asset" | awk '{print $1}'); fi
[ -n "$want" ] && [ "$want" = "$got" ] || { echo "checksum mismatch: refused"; exit 1; }

# Both binaries or none: they come from one build. The old pair is copied first.
tar -xzf "$work/$asset" -C "$work" ktn-linter ktn-hook || { echo "INSTALL FAILED: extraction, nothing changed"; exit 1; }
stage=$(mktemp -d "$target/.ktn.XXXXXX") || { echo "INSTALL FAILED: $target, nothing changed"; exit 1; }
for f in ktn-linter ktn-hook; do
    { [ ! -e "$target/$f" ] || cp -p "$target/$f" "$stage/$f.old"; } &&
        cp "$work/$f" "$stage/$f" && chmod 755 "$stage/$f" ||
        { rm -rf "$stage"; echo "INSTALL FAILED: copy into $target, nothing changed"; exit 1; }
done
if ! { mv -f "$stage/ktn-linter" "$target/ktn-linter" && mv -f "$stage/ktn-hook" "$target/ktn-hook"; }; then
    for f in ktn-linter ktn-hook; do
        [ ! -e "$stage/$f" ] || continue        # still staged: the old one is in place
        if [ -e "$stage/$f.old" ]; then mv -f "$stage/$f.old" "$target/$f"; else rm -f "$target/$f"; fi ||
            { echo "INSTALL FAILED: put $stage/$f.old back as $target/$f by hand"; exit 1; }
    done
    rm -rf "$stage"; echo "INSTALL FAILED: the previous state is back"; exit 1
fi
rm -rf "$stage"
"$target/ktn-linter" version
```

On `INSTALL FAILED` or a refusal, stop: give the message as it is and heal nothing else.

When it says that the folder is not on PATH, tell the user to add it to their
shell's profile (edit none yourself) and to restart the session, then stop: this
session cannot see the new binary.

Otherwise run `ktn-check.sh` again: `hooks.client_build` reports a client of another
build. When only `project-linter` was found, it is left in place and reported.
