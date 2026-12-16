#!/usr/bin/env bash
# Tests of agents-sync.sh, with local git repos instead of a forge.
# Usage: tests/agents-sync.test.sh       (requires git)
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SYNC="${SYNC:-$ROOT/config/managed/agents-sync.sh}"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
unset CLAUDE_CONFIG_DIR CLAUDE_AGENTS_PUSH
mkdir -p "$HOME"
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main
git config --global protocol.file.allow always

# In the container, git refuses pushes: setting up the test repositories goes
# through the real git.
REAL_GIT=git
[ -x /usr/lib/git-core/git ] && REAL_GIT=/usr/lib/git-core/git

fail=0
n=0
ok() { # <description> <command...>
    local what=$1; shift
    n=$((n + 1))
    if ! "$@" >/dev/null 2>&1; then
        fail=$((fail + 1))
        echo "FAIL  $what"
    fi
}
no() { local what=$1; shift; ok "$what" not "$@"; }
not() { ! "$@"; }
contains() { grep -qF -- "$2" "$1"; }

commit_file() { # <repo> <file> <content>
    mkdir -p "$(dirname "$1/$2")"
    printf '%s\n' "$3" > "$1/$2"
    git -C "$1" add "$2" && git -C "$1" commit -q -m "$2"
}

# A "forge": team agent repo, with two projects
git init -q "$TMP/forge-src"
commit_file "$TMP/forge-src" platform/CLAUDE.md "Map of the platform"
commit_file "$TMP/forge-src" platform/agents/api.md "api agent (team)"
commit_file "$TMP/forge-src" other/agents/front.md "front agent (other project)"
commit_file "$TMP/forge-src" other/agents/unused.md "unrelated agent"
git clone -q --bare "$TMP/forge-src" "$TMP/forge.git"
git -C "$TMP/forge-src" remote add origin "$TMP/forge.git"

# A personal agent repo: local working copy, higher priority
git init -q "$TMP/personal-src"
commit_file "$TMP/personal-src" platform/agents/infra.md "infra agent (personal)"
git clone -q --bare "$TMP/personal-src" "$TMP/personal.git"
git clone -q "$TMP/personal.git" "$TMP/personal"

# The launched project: multirepo api + front + infra + no-agent
P="$TMP/platform"
for r in api front infra no-agent; do
    git init -q "$P/$r"
    git -C "$P/$r" remote add origin "git@example.com:acme/$r.git"
done
mkdir -p "$P/not-a-repo"

export CLAUDE_AGENTS_REPOS="personal=$TMP/personal,team=file://$TMP/forge.git,broken=file://$TMP/missing.git"
A="$HOME/.claude/agents"
CTX="$HOME/.claude/agents-repos/session-context.md"
run() { (cd "$P" && bash "$SYNC"); }

# --- First launch
ok "the script ends without error" run
ok "team repo cloned" test -d "$HOME/.claude/agents-repos/team/.git"
ok "api agent linked (project of the same name)" contains "$A/api.md" "api agent (team)"
ok "front agent linked (other project)" contains "$A/front.md" "front agent"
ok "infra agent linked (local copy)" contains "$A/infra.md" "infra agent (personal)"
no "no link for a repo without agent" test -e "$A/no-agent.md"
no "agents not asked for are not linked" test -e "$A/unused.md"
ok "project context passed on" contains "$CTX" "Map of the platform"
ok "fetched agents reported" contains "$CTX" 'Agent `api` fetched'
ok "unreachable repo reported" contains "$CTX" '`broken` unreachable'
no "unreachable repo not cloned" test -d "$HOME/.claude/agents-repos/broken"

# --- Second launch: nothing new
ok "second launch" run
no "nothing to report for already linked agents" contains "$CTX" "fetched"
ok "the context is still passed on" contains "$CTX" "Map of the platform"

# --- Update on the forge, recent check: no fetch
commit_file "$TMP/forge-src" platform/agents/api.md "api agent v2"
"$REAL_GIT" -C "$TMP/forge-src" push -q origin main
ok "launch within the delay" run
ok "no update before the delay" contains "$A/api.md" "api agent (team)"

# --- Delay exceeded: update fetched and summarized
export CLAUDE_AGENTS_CHECK_HOURS=0
ok "launch after the delay" run
ok "update fetched" contains "$A/api.md" "api agent v2"
ok "update summarized" contains "$CTX" '`team` updated'

# --- Local copy with uncommitted changes: never touched
git clone -q "$TMP/personal.git" "$TMP/personal-other"
commit_file "$TMP/personal-other" platform/agents/infra.md "infra agent v2"
"$REAL_GIT" -C "$TMP/personal-other" push -q origin main
echo "draft" > "$TMP/personal/draft.md"
ok "launch with a modified local copy" run
ok "local copy not moved forward" contains "$TMP/personal/platform/agents/infra.md" "infra agent (personal)"
ok "draft kept" contains "$TMP/personal/draft.md" "draft"
ok "delay reported" contains "$CTX" "uncommitted changes"
rm "$TMP/personal/draft.md"
ok "launch with a clean local copy" run
ok "local copy moved forward" contains "$TMP/personal/platform/agents/infra.md" "infra agent v2"

# --- An agent local to the project has priority, a broken link is repaired
rm "$A/front.md" && mkdir -p "$P/.claude/agents" && echo local > "$P/.claude/agents/front.md"
ln -sfn "$TMP/nowhere.md" "$A/api.md"
ok "launch with a local agent and a broken link" run
no "local agent: no link" test -e "$A/front.md"
ok "broken link repaired" contains "$A/api.md" "api agent v2"

# --- Mono-repo, and no CLAUDE_AGENTS_REPOS
rm -f "$A"/*.md
ok "mono-repo launch" sh -c "cd '$P/api' && bash '$SYNC'"
ok "mono-repo: agent linked from another project" contains "$A/api.md" "api agent v2"
unset CLAUDE_AGENTS_REPOS
rm -f "$CTX"
ok "without agent repos: does nothing" run
no "without agent repos: no context" test -e "$CTX"

if [ "$fail" -gt 0 ]; then
    echo "agents-sync: $fail failure(s) out of $n"
    [ -f "$CTX" ] && { echo "--- last context:"; cat "$CTX"; }
    exit 1
fi
echo "agents-sync: $n checks OK"
