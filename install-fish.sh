#!/usr/bin/env bash
# Installs the fish function `claude-docker` (+ the `clauded` abbreviation).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
FISH_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/fish"

mkdir -p "$FISH_DIR/functions" "$FISH_DIR/conf.d"
ln -sf "$REPO_DIR/fish/claude-docker.fish" "$FISH_DIR/functions/claude-docker.fish"

cat > "$FISH_DIR/conf.d/claude-docker.fish" <<CONF
set -gx CLAUDE_DOCKER_REPO "$REPO_DIR"
abbr -a clauded claude-docker
CONF

echo "Installed. Open a new fish shell, then run 'claude-docker' (or 'clauded') in a project."
