#!/usr/bin/env bash
# update-repo-mode.sh
#
# Detect whether the current repository is the devcontainer-template itself
# (template mode) or a project that consumes it (downstream mode). It only
# prints the mode. /kodflow-devops:update reads it: in template mode, update.sh
# leaves the files alone and --fix-features bumps and stages the feature
# versions, then the skill commits, pushes and opens the pull request, after the
# user's yes; in downstream mode, --fix-features refreshes the feature caches
# and asks for a "Rebuild Without Cache".
#
# Output: a single line, either "template" or "downstream".
# Exit: always 0 (best-effort detection; unknown defaults to downstream).

set -euo pipefail

remote_url="$(git remote get-url origin 2>/dev/null || echo '')"

if [[ "$remote_url" =~ (github\.com[:/]|gitlab\.com[:/])kodflow/devcontainer-template(\.git)?$ ]]; then
    echo "template"
    exit 0
fi

# Some forks or mirrors may drop the kodflow/ prefix; fall back to repo name.
if [[ "$remote_url" =~ /devcontainer-template(\.git)?$ ]]; then
    echo "template"
    exit 0
fi

echo "downstream"
