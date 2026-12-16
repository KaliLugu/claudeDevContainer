#!/usr/bin/env bash
# Tests of the git wrapper (config/managed/bin/git), to run INSIDE the
# container, where /usr/bin/git forwards to it: tests/docker.test.sh does it.
set -u

if ! grep -qs /etc/claude-code/bin/git /usr/bin/git || [ ! -f /etc/claude-code/bin/git ]; then
    echo "git-wrapper: to run inside the container (see tests/docker.test.sh)"
    exit 1
fi

HOOK=/etc/claude-code/hooks/push-guard.sh
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_SYSTEM=/dev/null
unset CLAUDE_CONFIG_DIR CLAUDE_AGENTS_REPOS CLAUDE_AGENTS_PUSH CLAUDE_PUSH_ALLOW
mkdir -p "$HOME"
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main

fail=0
n=0
ok() { # <description> <command...>
    local what=$1; shift
    n=$((n + 1))
    if ! "$@" >"$TMP/out" 2>&1; then
        fail=$((fail + 1))
        echo "FAIL  $what"
        tail -n 8 "$TMP/out" | sed 's/^/    /'
    fi
}
no() { local what=$1; shift; ok "$what" not "$@"; }
not() { ! "$@"; }

# An "api" repo with a local remote, so that allowed pushes go through
git init -q --bare "$TMP/api.git"
git clone -q "$TMP/api.git" "$TMP/api" 2>/dev/null
cd "$TMP/api" || exit 1
git checkout -q -b main
echo a > a.txt && git add a.txt && git commit -q -m a
remote_has() { /usr/lib/git-core/git -C "$TMP/api.git" rev-parse -q --verify "refs/heads/$1" >/dev/null; }
hook() { # <Bash command>
    jq -n --arg c "$1" --arg d "$PWD" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' | bash "$HOOK"
}

# What is not a push is left alone
ok "git status passes" git status
ok "git log passes" git log --oneline
echo b > b.txt
ok "git stash push passes" git stash push -u -m test
ok "git stash pop passes" git stash pop
ok "git commit -m 'push' passes" git commit -q --allow-empty -m "before the push"

# Push without approval or exception: refused, nothing reaches the remote
no "git push refused" git push origin main
ok "explanation message" sh -c 'git push origin main 2>&1 | grep -q "push refused"'
no "nothing on the remote" remote_has main
no "push refused from a script" bash -c 'git push origin main'
no "push refused with -C" git -C "$TMP/api" push origin main
no "push refused with -c" git -c user.name=x push origin main
no "push refused through /usr/bin/git" /usr/bin/git push origin main
no "push refused with sudo" sudo -E git -C "$TMP/api" -c safe.directory=* push origin main
no "send-pack refused" git send-pack "$TMP/api.git" main
no "still nothing on the remote" remote_has main

# Approval requested by the hook: the push of this command goes through
ok "the hook asks for approval" sh -c "$(declare -f hook); HOOK=$HOOK; hook 'git push origin main' | grep -q '\"ask\"'"
ok "push accepted after the approval request" git push origin main
ok "the push reached the remote" remote_has main

# The approval does not apply to the next command
hook "ls" >/dev/null
git checkout -q -b other
no "push refused on the next command" git push origin other
no "nothing more on the remote" remote_has other

# CLAUDE_PUSH_ALLOW exception: goes through without approval, within its scope only
export CLAUDE_PUSH_ALLOW="api:claude/*"
git checkout -q -b claude/test
ok "push of an allowed branch" git push -u origin claude/test
ok "allowed branch reached the remote" remote_has claude/test
no "push --force refused despite the exception" git push --force origin claude/test
no "other branch still refused" git push origin other
no "refspec to another branch refused" git push origin claude/test:main

if [ "$fail" -gt 0 ]; then
    echo "git-wrapper: $fail failure(s) out of $n"
    exit 1
fi
echo "git-wrapper: $n checks OK"
