#!/usr/bin/env bash
# Updates the versions pinned at the top of the dockerfile: Claude Code, mise and
# the SHA-256 checksums of the mise binaries.
# Usage: scripts/update-versions.sh            writes the new versions
#        scripts/update-versions.sh --check    writes nothing, exits 1 if there are any
# CLAUDE_CHANNEL=stable follows the Claude Code stable channel (default: latest).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DOCKERFILE="${DOCKERFILE:-$ROOT/dockerfile}"
CHANNEL="${CLAUDE_CHANNEL:-latest}"
CHECK=""
[[ "${1:-}" == "--check" ]] && CHECK=1

current() { sed -n "s/^ARG $1=//p" "$DOCKERFILE"; }
set_arg() {
    local tmp
    tmp="$(mktemp)"
    sed "s|^ARG $1=.*|ARG $1=$2|" "$DOCKERFILE" > "$tmp"
    cat "$tmp" > "$DOCKERFILE"
    rm -f "$tmp"
}
die() { echo "update-versions: $*" >&2; exit 2; }

# --- Claude Code
claude_new="$(curl -fsSL "https://downloads.claude.ai/claude-code-releases/$CHANNEL")" ||
    die "Claude Code version not found (channel $CHANNEL)"
[[ "$claude_new" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected Claude Code version: $claude_new"

# --- mise: latest release, then its checksums
mise_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/jdx/mise/releases/latest)" ||
    die "latest mise release not found"
mise_new="${mise_url##*/}"
[[ "$mise_new" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected mise version: $mise_new"

changed=0
report() { # <name> <current> <new>
    if [[ "$2" != "$3" ]]; then
        echo "$1: $2 → $3"
        changed=1
    fi
}

claude_cur="$(current CLAUDE_VERSION)"
mise_cur="$(current MISE_VERSION)"
report "Claude Code" "$claude_cur" "$claude_new"
report "mise" "$mise_cur" "$mise_new"

if [[ "$changed" == 0 ]]; then
    echo "Versions up to date: Claude Code $claude_cur, mise $mise_cur"
    exit 0
fi
[[ -z "$CHECK" ]] || exit 1

if [[ "$mise_cur" != "$mise_new" ]]; then
    sums="$(curl -fsSL "https://github.com/jdx/mise/releases/download/$mise_new/SHASUMS256.txt")" ||
        die "mise $mise_new checksums not found"
    sum_of() {
        local s
        s="$(printf '%s\n' "$sums" | awk -v f="mise-$mise_new-linux-$1" '$2 == f || $2 == "./" f { print $1 }')"
        [[ "$s" =~ ^[0-9a-f]{64}$ ]] || die "mise $mise_new linux-$1 checksum not found"
        printf '%s\n' "$s"
    }
    amd64="$(sum_of x64)"
    arm64="$(sum_of arm64)"
    set_arg MISE_VERSION "$mise_new"
    set_arg MISE_SHA256_AMD64 "$amd64"
    set_arg MISE_SHA256_ARM64 "$arm64"
fi
[[ "$claude_cur" == "$claude_new" ]] || set_arg CLAUDE_VERSION "$claude_new"
