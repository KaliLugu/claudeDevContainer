# Runs Claude Code in the container with the current folder as the project.
# Sourced from ~/.bashrc by install-bash.sh; CLAUDE_DOCKER_REPO points to this repo.
claude-docker() {
    if [[ -z "${CLAUDE_DOCKER_REPO:-}" ]]; then
        echo "claude-docker: CLAUDE_DOCKER_REPO is not set" >&2
        return 1
    fi
    "$CLAUDE_DOCKER_REPO/bin/claude-docker" "$@"
}

alias clauded=claude-docker
