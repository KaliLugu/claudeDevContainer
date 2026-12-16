#!/usr/bin/env bash
# Installs the bash function `claude-docker` (+ the `clauded` alias) through ~/.bashrc.
# Safe to run again: the existing block is replaced.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
BASHRC="${BASHRC:-$HOME/.bashrc}"
BEGIN="# >>> claude-docker >>>"
END="# <<< claude-docker <<<"

touch "$BASHRC"

# Removes a previous block, if any (e.g. if the repo was moved)
if grep -qF "$BEGIN" "$BASHRC"; then
    tmp="$(mktemp)"
    sed "/^$BEGIN\$/,/^$END\$/d" "$BASHRC" > "$tmp"
    cat "$tmp" > "$BASHRC"
    rm -f "$tmp"
fi

{
    echo "$BEGIN"
    printf 'export CLAUDE_DOCKER_REPO=%q\n' "$REPO_DIR"
    echo 'source "$CLAUDE_DOCKER_REPO/bash/claude-docker.bash"'
    echo "$END"
} >> "$BASHRC"

echo "Installed in $BASHRC. Run 'source $BASHRC' (or open a new shell), then 'claude-docker' (or 'clauded') in a project."
