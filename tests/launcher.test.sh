#!/usr/bin/env bash
# Launcher tests without Docker: a fake docker binary prints the arguments of
# `docker run` instead of starting the container.
# Usage: tests/launcher.test.sh       (bash, basic tools; Linux or macOS)
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/proj" "$TMP/m/Models" "$TMP/m/tex" "$TMP/m/with space" "$TMP/other/tex"
# Fake docker: `run … start.sh` prints its arguments one per line; the GPU
# probe (`run --gpus`) succeeds if FAKE_GPU=1; the rest (build, inspect) succeeds.
cat > "$TMP/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    *start.sh*) printf '%s\n' "$@" ;;
    *--gpus*) [ "${FAKE_GPU:-}" = 1 ] ;;
esac
EOF
chmod +x "$TMP/bin/docker"
echo "CLAUDE_CODE_OAUTH_TOKEN=x" > "$TMP/env"

fail=0
n=0
launch() { # <arguments…>: output (stdout and stderr) of the launcher
    (cd "$TMP/proj" && PATH="$TMP/bin:$PATH" CLAUDE_DOCKER_ENV_FILE="$TMP/env" \
        CLAUDE_DOCKER_MOUNTS_FILE="$TMP/mounts" bash "$ROOT/bin/claude-docker" "$@" 2>&1)
}
check() { # <description> <expected|!absent> <launcher arguments…>
    local what=$1 want=$2 out
    shift 2
    n=$((n + 1))
    out="$(launch "$@")"
    if [[ "$want" == '!'* ]]; then
        ! printf '%s\n' "$out" | grep -qF -- "${want#!}" && return
    else
        printf '%s\n' "$out" | grep -qF -- "$want" && return
    fi
    fail=$((fail + 1))
    echo "FAIL  $what"
    printf '%s\n' "$out" | tail -n 20 | sed 's/^/    /'
}

# --- Extra folders
check "no mounts file: empty list" "CLAUDE_DOCKER_MOUNTS=" --version
cat > "$TMP/mounts" <<EOF
# comment
$TMP/m/Models
  $TMP/m/tex:ro   # textures
$TMP/m/with space:/data/x/:rw
$TMP/m/missing
$TMP/other/tex
$TMP/other/tex:/mnt/tex2
/:relative
EOF
printf '%s\r\n' "$TMP/m/Models:/crlf" >> "$TMP/mounts"
check "default destination /mnt/<name>" "$TMP/m/Models:/mnt/Models" --version
check "read-only, spaces and comment stripped" "$TMP/m/tex:/mnt/tex:ro" --version
check "chosen destination, path with a space, :rw" "$TMP/m/with space:/data/x" --version
check "Windows line ending stripped" "$TMP/m/Models:/crlf" --version
check "missing source reported" "$TMP/m/missing not found" --version
check "duplicate destination reported" "/mnt/tex already used" --version
check "same name with another destination accepted" "$TMP/other/tex:/mnt/tex2" --version
check "relative destination refused" "invalid destination 'relative'" --version
check "list passed to Claude" "CLAUDE_DOCKER_MOUNTS=/mnt/Models,/mnt/tex:ro,/data/x,/mnt/tex2,/crlf" --version
check "claude arguments passed on" "--version" --version

# --- GPU
check "without --gpu: no GPU" "!--gpus" --version
if [[ "$(uname -s)" == Darwin ]]; then
    check "--gpu on macOS reported" "has no access to the GPU" --gpu --version
else
    check "--gpu: unavailable NVIDIA GPU reported" "NVIDIA GPU not reachable" --gpu --version
    check "--gpu: starts without GPU if unavailable" "!--gpus" --gpu --version
    FAKE_GPU=1 check "--gpu: all NVIDIA GPUs" "NVIDIA_DRIVER_CAPABILITIES=all" --gpu --version
    FAKE_GPU=1 check "--gpu: Claude knows it" "CLAUDE_DOCKER_GPU=nvidia" --gpu --version
    FAKE_GPU=1 check "--gpu=0,1: chosen GPUs" '"device=0,1"' --gpu=0,1 --version
    FAKE_GPU=1 CLAUDE_DOCKER_GPU=all check "CLAUDE_DOCKER_GPU from the environment" "CLAUDE_DOCKER_GPU=nvidia" --version
    echo "CLAUDE_DOCKER_GPU=1" >> "$TMP/env"
    FAKE_GPU=1 check "CLAUDE_DOCKER_GPU from .env" "CLAUDE_DOCKER_GPU=nvidia" --version
    echo "CLAUDE_CODE_OAUTH_TOKEN=x" > "$TMP/env"
    if [[ ! -d /dev/dri ]]; then
        check "--gpu=dri without /dev/dri reported" "/dev/dri missing" --gpu=dri --version
    fi
fi
check "unknown GPU value reported" "unknown value 'foo'" --gpu=foo --version
check ".env value overridden when there is no GPU" "CLAUDE_DOCKER_GPU=" --gpu=foo --version

# --- Update prompt (terminal simulated with util-linux `script`)
if script --version 2>/dev/null | grep -q util-linux; then
    export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
    U="$TMP/update"
    # "origin" is a regular repo where we commit directly (no push)
    mkdir -p "$U/origin/bin"
    cp "$ROOT/bin/claude-docker" "$U/origin/bin/"
    cp "$ROOT/dockerfile" "$ROOT/.gitignore" "$U/origin/"
    (cd "$U/origin" && git init -q && git add -A && git commit -qm v1)
    git clone -q "$U/origin" "$U/cd"
    new_commit() { (cd "$U/origin" && echo "$1" > "$1" && git add "$1" && git commit -qm "$1"); }
    in_tty() { # <answer>: runs the clone's launcher in a simulated terminal
        (cd "$TMP/proj" && printf '%s\n' "$1" | PATH="$TMP/bin:$PATH" CLAUDE_DOCKER_ENV_FILE="$TMP/env" \
            CLAUDE_DOCKER_MOUNTS_FILE=/nowhere script -qec "bash '$U/cd/bin/claude-docker' --version" /dev/null 2>&1)
    }
    tcheck() { # <description> <expected|!absent> <answer>
        local out
        n=$((n + 1))
        out="$(in_tty "$3")"
        if [[ "$2" == '!'* ]]; then
            ! printf '%s\n' "$out" | grep -qF -- "${2#!}" && return
        else
            printf '%s\n' "$out" | grep -qF -- "$2" && return
        fi
        fail=$((fail + 1))
        echo "FAIL  $1"
        printf '%s\n' "$out" | tail -n 10 | sed 's/^/    /'
    }
    tcheck "up to date: no question" "!update is available" n
    new_commit c2
    rm -f "$U/cd/.update-check"
    tcheck "behind: question asked" "1 new commit(s) on origin/" n
    tcheck "no: normal launch" "start.sh" n
    tcheck "less than 24 h later: no new question" "!update is available" n
    rm -f "$U/cd/.update-check"
    tcheck "yes: update" "claude-docker: updated." y
    n=$((n + 1)); [[ -f "$U/cd/c2" ]] || { fail=$((fail + 1)); echo "FAIL  yes: commits fetched"; }
    new_commit c3
    rm -f "$U/cd/.update-check"
    tcheck "don't ask again" "update check disabled" d
    tcheck "never asked afterwards" "!update is available" y
    echo 0 > "$U/cd/.update-check"
    CLAUDE_DOCKER_UPDATE_CHECK=0 tcheck "CLAUDE_DOCKER_UPDATE_CHECK=0: disabled" "!update is available" y
    echo 0 > "$U/cd/.update-check"
    n=$((n + 1))
    if (cd "$TMP/proj" && echo y | PATH="$TMP/bin:$PATH" CLAUDE_DOCKER_ENV_FILE="$TMP/env" \
        bash "$U/cd/bin/claude-docker" --version 2>&1) | grep -qF "update is available"; then
        fail=$((fail + 1)); echo "FAIL  no terminal: no question"
    fi
else
    echo "(update prompt not tested: util-linux script missing)"
fi

if [ "$fail" -gt 0 ]; then
    echo "launcher: $fail failure(s) out of $n"
    exit 1
fi
echo "launcher: $n checks OK"
