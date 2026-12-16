#!/usr/bin/env bash
# PreToolUse hook (Bash): anything that publishes to a remote (git push, PR
# merge) asks for the user's approval, except the cases of push-policy.sh.
# When in doubt (unresolved path, --force, unusual refspec), it asks.
set -u

# shellcheck source=config/managed/hooks/push-policy.sh
. "$(dirname "$0")/push-policy.sh"

# An approval only applies to the command that got it
push_mark_clear

input="$(cat)"
case "$input" in *push*|*merge*|*send-pack*|*receive-pack*) ;; *) exit 0 ;; esac

if ! command -v jq >/dev/null 2>&1; then
    echo "push-guard: jq missing from the image, restart with claude-docker --rebuild" >&2
    exit 2
fi

cmd="$(printf '%s' "$input" | jq -r '.tool_input.command // empty')"
cwd="$(printf '%s' "$input" | jq -r '.cwd // empty')"
[ -n "$cwd" ] || cwd="$PWD"

ask() {
    jq -n --arg r "$1" '{hookSpecificOutput: {hookEventName: "PreToolUse",
        permissionDecision: "ask", permissionDecisionReason: $r}}'
    exit 0
}

# Splits the command into simple commands
segments="$(printf '%s\n' "$cmd" | sed -e 's/&&/;/g' -e 's/||/;/g' -e 's/\$(/;/g' | tr ';|()`&' '\n')"

dir="$(real "$cwd")"
while IFS= read -r seg; do
    set -f
    # shellcheck disable=SC2086
    set -- $seg
    set +f
    [ $# -gt 0 ] || continue

    if [ "$1" = cd ] && [ $# -ge 2 ]; then
        t=${2//\"/}; t=${t//\'/}
        dir="$(resolve "$t" "$dir")"
        continue
    fi

    while [ $# -gt 0 ]; do
        tok=${1//\"/}; tok=${tok//\'/}
        shift
        case "$tok" in
            gh|*/gh)
                if [ "${1:-}" = pr ] && [ "${2:-}" = merge ]; then
                    ask "PR merge: user approval required."
                fi
                break ;;
            git-send-pack|*/git-send-pack|git-receive-pack|*/git-receive-pack)
                push_mark_set
                ask "Internal push command: user approval required." ;;
            git|*/git|*/git.distrib) ;;
            *) continue ;;
        esac

        # git global options, up to the subcommand
        gdir=$dir
        while [ $# -gt 0 ]; do
            tok=${1//\"/}; tok=${tok//\'/}
            case "$tok" in
                -C) t=${2:-}; t=${t//\"/}; t=${t//\'/}
                    gdir="$(resolve "$t" "$gdir")"; shift 2 2>/dev/null || shift ;;
                -c|--git-dir|--work-tree|--namespace) shift 2 2>/dev/null || shift ;;
                --git-dir=*|--work-tree=*) gdir=""; shift ;;
                -*) shift ;;
                *) break ;;
            esac
        done
        if [ "${1:-}" = send-pack ]; then
            push_mark_set
            ask "Internal push command: user approval required."
        fi
        if [ "${1:-}" = push ]; then
            shift
            args=()
            for t in "$@"; do t=${t//\"/}; t=${t//\'/}; args+=("$t"); done
            if ! push_allowed "$gdir" ${args[@]+"${args[@]}"}; then
                push_mark_set
                ask "git push outside the allowed cases (CLAUDE_AGENTS_PUSH, CLAUDE_PUSH_ALLOW): user approval required."
            fi
        fi
        break
    done
done <<EOF
$segments
EOF

exit 0
