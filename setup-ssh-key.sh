#!/usr/bin/env bash
# Creates an SSH key dedicated to Claude, mounted in the container as ~/.ssh.
# The key stays in ssh/ (ignored by git): your own key is never exposed.
# Safe to run again: an existing key is not overwritten.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SSH_DIR="$REPO_DIR/ssh"
KEY="$SSH_DIR/id_ed25519"

mkdir -p "$SSH_DIR"
chmod 700 "$SSH_DIR"

if [[ -f "$KEY" ]]; then
    echo "Key already exists: $KEY"
else
    # No passphrase: Claude cannot type it. So keep this key's rights on the
    # forge to a minimum (see README).
    ssh-keygen -t ed25519 -N "" -C "claude-docker@$(hostname)" -f "$KEY" >/dev/null
    echo "Key created: $KEY"
fi

if [[ ! -f "$SSH_DIR/config" ]]; then
    cat > "$SSH_DIR/config" <<'CONF'
Host *
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
    # Accepts an unknown host's fingerprint on first connection, then
    # refuses any change. ~/.ssh is read-only: fingerprints go to the config
    # volume.
    StrictHostKeyChecking accept-new
    UserKnownHostsFile ~/.claude/ssh_known_hosts ~/.ssh/known_hosts
CONF
fi
touch "$SSH_DIR/known_hosts"
chmod 600 "$KEY" "$SSH_DIR/config" "$SSH_DIR/known_hosts"

cat <<MSG

Public key to add on your forge (GitHub, GitLab…):

$(cat "$KEY.pub")

  - Deploy key of a repo (recommended): Settings → Deploy keys,
    leave "Allow write access" unchecked if Claude does not need to push.
  - Or account key: Settings → SSH and GPG keys (access to all your repos).

It will be mounted in the container the next time claude-docker starts.
Test from the container: ssh -T git@github.com
MSG
