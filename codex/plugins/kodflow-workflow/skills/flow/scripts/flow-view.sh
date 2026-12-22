#!/bin/bash
# ============================================================================
# flow-view.sh - Print one view of the workflow, or the card of one skill
# Usage: flow-view.sh map|path|artifacts|hooks|agents|choose|all [--ascii]
#        flow-view.sh card <skill> [--ascii]
# Exit 0 = printed · 2 = usage, or no such view or card
# ============================================================================
# The drawings live in diagrams.md and the cards in reference.md, laid out by
# hand. This script prints them unchanged, followed by the legend for a view.
# --ascii maps one character to one 7-bit character, so the columns still line
# up. kodflow-hooks runs it too, to answer a typed /flow without calling Claude.
# ============================================================================

set -u

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
usage() { echo "usage: flow-view.sh map|path|artifacts|hooks|agents|choose|all|card <skill> [--ascii]" >&2; exit 2; }

ascii=0; view=""; skill=""
for a in "$@"; do
    case "$a" in
        --ascii) ascii=1 ;;
        *) if [ -z "$view" ]; then view="$a"; elif [ -z "$skill" ]; then skill="$a"; else usage; fi ;;
    esac
done
[ "$view" = card ] || [ -z "$skill" ] || usage

# The fenced block under "## NAME" of diagrams.md, without its fences.
block() {
    awk -v h="## $1" '
        { sub(/\r$/, "") }
        /^## / { on = ($0 == h); next }
        on && /^```/ { if (inside) exit; inside = 1; next }
        on && inside { print }' "$dir/diagrams.md"
}

# The section "## /name" of reference.md, up to the rule that ends it.
card() {
    awk -v h="## /$1" '
        { sub(/\r$/, "") }
        /^## / { on = ($0 == h || index($0, h " ") == 1) }
        /^---$/ { on = 0 }
        on { print }' "$dir/reference.md"
}

# One character for one, in any locale: every pattern is a literal, never a
# bracket list, which a C locale would read byte by byte.
to_ascii() {
    if [ "$ascii" = 0 ]; then cat; return; fi
    sed -e 's/─/-/g; s/━/-/g; s/═/=/g; s/—/-/g; s/│/|/g; s/║/|/g' \
        -e 's/┌/+/g; s/┐/+/g; s/└/+/g; s/┘/+/g; s/├/+/g; s/┤/+/g; s/┬/+/g; s/┴/+/g' \
        -e 's/╔/+/g; s/╗/+/g; s/╚/+/g; s/╝/+/g; s/╭/+/g; s/╮/+/g; s/╯/+/g; s/╰/+/g' \
        -e 's/▼/v/g; s/▲/^/g; s/▶/>/g; s/→/>/g; s/◀/</g; s/◆/*/g; s/≤/</g; s/×/x/g' \
        -e 's/·/./g; s/…/./g; s/«/"/g; s/»/"/g' \
        -e 's/é/e/g; s/è/e/g; s/ê/e/g; s/à/a/g; s/ç/c/g; s/É/E/g'
}

case "$view" in
    map|path|artifacts|hooks|agents|choose)
        name="$(printf '%s' "$view" | tr '[:lower:]' '[:upper:]')"
        out="$(block "$name")"
        [ -n "$out" ] || usage
        { printf '%s\n\n' "$out"; block LEGEND; } | to_ascii ;;
    all)
        { for name in MAP PATH ARTIFACTS HOOKS AGENTS CHOOSE; do
              printf '%s\n\n' "$name"; block "$name"; printf '\n\n'
          done
          block LEGEND; } | to_ascii ;;
    card)
        case "$skill" in ''|*[!a-z0-9-]*) usage ;; esac
        out="$(card "$skill")"
        [ -n "$out" ] || { echo "no card for $skill" >&2; exit 2; }
        printf '%s\n' "$out" | to_ascii ;;
    *) usage ;;
esac
