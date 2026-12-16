#!/usr/bin/env bash
# Command run in the container by claude-docker: prepares the session, then
# starts Claude with the arguments it received.
if [ -n "${CLAUDE_AGENTS_REPOS:-}" ]; then
    bash /etc/claude-code/agents-sync.sh ||
        echo "claude-docker: agent repos sync failed (ignored)" >&2
fi
exec claude "$@"
