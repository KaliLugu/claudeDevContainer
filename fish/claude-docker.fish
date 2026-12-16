# Runs Claude Code in the container with the current folder as the project.
# The repo is derived from the real location of this file (following the link
# installed by install-fish.sh); CLAUDE_DOCKER_REPO overrides it.
set -l __claude_docker_file (realpath (status --current-filename) 2>/dev/null)
if not set -q CLAUDE_DOCKER_REPO; and test -n "$__claude_docker_file"
    set -gx CLAUDE_DOCKER_REPO (dirname (dirname $__claude_docker_file))
end

function claude-docker --description 'Claude Code in Docker, project = current folder'
    if not set -q CLAUDE_DOCKER_REPO; or not test -x $CLAUDE_DOCKER_REPO/bin/claude-docker
        echo "claude-docker: repo not found, run install-fish.sh or set CLAUDE_DOCKER_REPO" >&2
        return 1
    end
    $CLAUDE_DOCKER_REPO/bin/claude-docker $argv
end
