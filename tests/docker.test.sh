#!/usr/bin/env bash
# End-to-end tests: builds the image and runs the container the way a user
# would. Test image and volumes, removed at the end.
# Usage: tests/docker.test.sh            (requires Docker)
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
export CLAUDE_DOCKER_IMAGE="claude-code-test-$$"
export CLAUDE_DOCKER_CONFIG_VOLUME="claude-config-test-$$"
export CLAUDE_DOCKER_TOOLS_VOLUME="claude-tools-test-$$"
IMG=$CLAUDE_DOCKER_IMAGE

cleanup() {
    docker images --format '{{.Repository}}:{{.Tag}}' | grep "^$IMG" | xargs -r docker image rm -f >/dev/null 2>&1
    docker volume rm "$CLAUDE_DOCKER_CONFIG_VOLUME" "$CLAUDE_DOCKER_TOOLS_VOLUME" >/dev/null 2>&1
    rm -rf "$TMP"
}
trap cleanup EXIT

fail=0
n=0
ok() { # <description> <command...>
    local what=$1; shift
    n=$((n + 1))
    if ! "$@" >"$TMP/out" 2>&1; then
        fail=$((fail + 1))
        echo "FAIL  $what"
        tail -n 15 "$TMP/out" | sed 's/^/    /'
    fi
}
no() { local what=$1; shift; ok "$what" not "$@"; }
not() { ! "$@"; }
launch() { (cd "$TMP/proj" && bash "$ROOT/bin/claude-docker" "$@"); }
out_has() { local o; o="$("${@:2}" 2>&1)"; printf '%s\n' "$o" | grep -F -- "$1" >/dev/null; }
in_image() { docker run --rm "$@"; }

mkdir -p "$TMP/proj"

# The image builds even when the host GID already exists in Debian
# (20 = staff on macOS, dialout in the image)
ok "build with UID 501 / GID 20 (macOS)" \
    docker build -q --build-arg UID=501 --build-arg GID=20 -t "$IMG-macos" -f "$ROOT/dockerfile" "$ROOT"
ok "dev user is 501:20" out_has "501:20" in_image "$IMG-macos" sh -c 'echo "$(id -u):$(id -g)"'

ok "first launch: build and claude --version" out_has "Claude Code" launch --version
no "second launch: no rebuild" out_has "naming to" launch --version
ok "piped input does not block" sh -c "echo hello | (cd '$TMP/proj' && bash '$ROOT/bin/claude-docker' --version)"
ok "--no-sudo accepted before claude's arguments" out_has "Claude Code" launch --no-sudo --version

CAPS="--cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add FSETID --cap-add SETUID --cap-add SETGID --cap-add KILL --cap-add AUDIT_WRITE --cap-add NET_BIND_SERVICE"
# shellcheck disable=SC2086
ok "sudo works with the default mode capabilities" out_has root in_image $CAPS "$IMG" sudo id -un
no "sudo refused with --no-sudo" in_image --cap-drop ALL --security-opt no-new-privileges "$IMG" sudo true
ok "git works without the mounted wrapper" in_image "$IMG" git --version
ok "mise and jq present" in_image "$IMG" sh -c 'mise --version && jq --version'
pinned() { sed -n "s/^ARG $1=v\{0,1\}//p" "$ROOT/dockerfile"; }
ok "Claude Code at the pinned version" out_has "$(pinned CLAUDE_VERSION) " in_image "$IMG" claude --version
ok "mise at the pinned version" out_has "$(pinned MISE_VERSION) " in_image "$IMG" mise --version

ok "docker client, compose and buildx present" in_image "$IMG" sh -c 'docker --version && docker compose version && docker buildx version'

# --docker: the container drives the host's Docker, at the same path
ok "--docker accepted before claude's arguments" out_has "Claude Code" launch --docker --version
sock_gid="$(docker run --rm --entrypoint stat -v /var/run/docker.sock:/var/run/docker.sock "$IMG" -c %g /var/run/docker.sock)"
DOCKER_ARGS="-v /var/run/docker.sock:/var/run/docker.sock --group-add $sock_gid --network host"
# shellcheck disable=SC2086
ok "--docker: dev reaches the host daemon" in_image $DOCKER_ARGS "$IMG" docker info
no "without --docker: no daemon" in_image "$IMG" docker info
printf 'services:
  t:
    image: %s
    volumes: ["./:/p"]
    command: cat /p/marker
' "$IMG" > "$TMP/proj/compose.yaml"
echo "same path" > "$TMP/proj/marker"
# shellcheck disable=SC2086
ok "--docker: compose mounts the project by its host path" out_has "same path" \
    in_image $DOCKER_ARGS -v "$TMP/proj:$TMP/proj" -w "$TMP/proj" "$IMG" sh -c 'docker compose run --rm t && docker compose down'
rm "$TMP/proj/compose.yaml" "$TMP/proj/marker"
ok "--docker: missing chosen socket reported" out_has "Docker socket not found" \
    env CLAUDE_DOCKER_SOCKET=/nowhere.sock bash -c "cd '$TMP/proj' && bash '$ROOT/bin/claude-docker' --docker --version"

MANAGED="-v $ROOT/config/managed:/etc/claude-code:ro"
# shellcheck disable=SC2086
no "/etc/claude-code not modifiable, even with sudo" in_image $CAPS $MANAGED "$IMG" sudo touch /etc/claude-code/x
# shellcheck disable=SC2086
ok "managed-settings.json is valid" in_image $MANAGED "$IMG" jq -e '.hooks.PreToolUse and .hooks.SessionStart' /etc/claude-code/managed-settings.json
# shellcheck disable=SC2086
ok "push hook in the container" in_image $MANAGED -v "$ROOT/tests:/tests:ro" -e HOOK=/etc/claude-code/hooks/push-guard.sh "$IMG" bash /tests/push-guard.test.sh
# shellcheck disable=SC2086
ok "agents sync in the container" in_image $MANAGED -v "$ROOT/tests:/tests:ro" -e SYNC=/etc/claude-code/agents-sync.sh "$IMG" bash /tests/agents-sync.test.sh
# shellcheck disable=SC2086
ok "git wrapper in the container" in_image $MANAGED -v "$ROOT/tests:/tests:ro" "$IMG" bash /tests/git-wrapper.test.sh

mkdir -p "$TMP/proj/.claude-docker"
printf '# project tools\nfile\ntree  # directory tree\n' > "$TMP/proj/.claude-docker/packages"
ok "project packages: derived image built" out_has "installing the project packages" launch --version
no "project packages: no reinstall afterwards" out_has "installing the project packages" launch --version
pkg_image="$(docker images --format '{{.Repository}}:{{.Tag}}' | grep "^$IMG-pkg:" | head -n 1)"
ok "project packages: installed, dev user" in_image "$pkg_image" sh -c 'tree --version && file --version && [ "$(id -un)" = dev ]'
ok "--clean removes the package images" out_has "1 package image(s) removed" launch --clean
no "--clean: no derived image left" docker image inspect "$pkg_image"
ok "--clean with nothing to remove" out_has "0 package image(s)" launch --clean
echo 'tree; rm -rf /' > "$TMP/proj/.claude-docker/packages"
ok "invalid package name refused" out_has "invalid package name" launch --version

# Badly written settings: reported, without preventing the launch
cat > "$TMP/env" <<'ENV'
CLAUDE_CODE_OAUTH_TOKEN=
CLAUDE_AGENTS_REPOS=no-source,ok=git@example.com:a/b.git,missing=/nowhere
CLAUDE_AGENTS_PUSH=ok,unknown
CLAUDE_PUSH_ALLOW="api:claude/*",front
ENV
warned() { out_has "$1" env CLAUDE_DOCKER_ENV_FILE="$TMP/env" bash "$ROOT/bin/claude-docker" --version; }
rm -rf "$TMP/proj/.claude-docker"
cd "$TMP/proj" || exit 1
ok "invalid settings: the launch goes on" warned "Claude Code"
ok "empty token reported" warned "CLAUDE_CODE_OAUTH_TOKEN is empty"
ok "malformed agent repo entry reported" warned "expected name=source: 'no-source'"
ok "missing local agent repo reported" warned "agent repo 'missing' not found"
ok "unknown name in CLAUDE_AGENTS_PUSH reported" warned "'unknown' is not a repo"
ok "quotes reported" warned "CLAUDE_PUSH_ALLOW contains quotes"
ok "malformed CLAUDE_PUSH_ALLOW entry reported" warned "expected repo:branch: 'front'"
printf 'CLAUDE_CODE_OAUTH_TOKEN=x\nCLAUDE_PUSH_ALLOW=api:claude/*\n' > "$TMP/env"
no "valid settings: no warning" warned "claude-docker:"
rm "$TMP/env"
ok "missing settings file reported" warned "no $TMP/env file"

if [ "$fail" -gt 0 ]; then
    echo "docker: $fail failure(s) out of $n"
    exit 1
fi
echo "docker: $n checks OK"
