#!/usr/bin/env bash
# Syncs the agent repos (CLAUDE_AGENTS_REPOS) before Claude starts, from the
# launch folder:
#   1. clones the repos given by URL, fetches updates if the last check is
#      older than CLAUDE_AGENTS_CHECK_HOURS hours;
#   2. links into ~/.claude/agents/ the agents of the project's repos that lack one;
#   3. writes what Claude needs to know to agents-repos/session-context.md,
#      injected into the session by a SessionStart hook.
# Never modifies a local working copy that has uncommitted changes.
set -u

[ -n "${CLAUDE_AGENTS_REPOS:-}" ] || exit 0

CONF="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
STORE="$CONF/agents-repos"
AGENTS="$CONF/agents"
STATE="$STORE/state.tsv"
CONTEXT="$STORE/session-context.md"
LAUNCH="$(pwd -P)"
PROJECT="$(basename "$LAUNCH")"
MAX_AGE=$(( ${CLAUDE_AGENTS_CHECK_HOURS:-24} * 3600 ))
NOW="$(date +%s)"

mkdir -p "$STORE" "$AGENTS"
touch "$STATE"
rm -f "$CONTEXT"

export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=10}"

notes=""
note() { notes="$notes- $*"$'\n'; }

# Limits the duration of network commands when timeout(1) is available
net() { if command -v timeout >/dev/null 2>&1; then timeout 60 "$@"; else "$@"; fi; }

last_check() { awk -F'\t' -v n="$1" '$1 == n { print $2 }' "$STATE" | tail -n 1; }
record_check() {
    local tmp="$STATE.tmp"
    awk -F'\t' -v n="$1" '$1 != n' "$STATE" > "$tmp"
    printf '%s\t%s\n' "$1" "$NOW" >> "$tmp"
    mv "$tmp" "$STATE"
}

has_head() { git -C "$1" rev-parse -q --verify HEAD >/dev/null 2>&1; }

# Makes the <project> folder present in a partial clone
checkout_project() { # <hub> <clone|local> <project>
    [ "$2" = clone ] || return 0
    git -C "$1" sparse-checkout add "$3" >/dev/null 2>&1
}

# --- 1. Agent repos: clone and updates --------------------------------------

names=()
hubs=()
kinds=()

update_hub() { # <name> <hub> <clone|local>
    local name=$1 hub=$2 kind=$3 last new log
    last="$(last_check "$name")"
    case "$last" in ''|*[!0-9]*) last=0 ;; esac
    [ $(( NOW - last )) -ge "$MAX_AGE" ] || return 0

    # No upstream branch (repo without remote, or empty): nothing to fetch
    if ! git -C "$hub" rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
        record_check "$name"
        return 0
    fi
    if ! net git -C "$hub" fetch --quiet 2>/dev/null; then
        note "Agent repo \`$name\` unreachable: updates not checked."
        return 0
    fi
    new="$(git -C "$hub" rev-list --count 'HEAD..@{u}' 2>/dev/null || echo 0)"
    if [ "$new" -gt 0 ]; then
        log="$(git -C "$hub" log --oneline -n 5 'HEAD..@{u}' -- "$PROJECT" 2>/dev/null)"
        if [ "$kind" = local ] && [ -n "$(git -C "$hub" status --porcelain 2>/dev/null)" ]; then
            note "Agent repo \`$name\`: local copy is $new commit(s) behind, not updated because it has uncommitted changes."
        elif [ "$kind" = local ] && ! git -C "$hub" pull --ff-only --quiet 2>/dev/null; then
            note "Agent repo \`$name\`: local copy is $new commit(s) behind, branches have diverged, not updated."
        elif [ "$kind" = clone ] && ! git -C "$hub" pull --rebase --quiet 2>/dev/null; then
            git -C "$hub" rebase --abort >/dev/null 2>&1
            note "Agent repo \`$name\`: $new commit(s) to fetch, but the rebase failed (conflict with local commits)."
        elif [ -n "$log" ]; then
            note "Agent repo \`$name\` updated, for project \`$PROJECT\`:"$'\n'"$(printf '%s\n' "$log" | sed 's/^/    /')"
        fi
    fi
    record_check "$name"
}

IFS=, read -ra entries <<< "$CLAUDE_AGENTS_REPOS"
for entry in ${entries[@]+"${entries[@]}"}; do
    name=${entry%%=*}
    src=${entry#*=}
    [ -n "$name" ] && [ -n "$src" ] && [ "$name" != "$entry" ] || continue
    case "$src" in
        /*)
            hub=$src; kind=local
            if ! git -C "$hub" rev-parse --git-dir >/dev/null 2>&1; then
                note "Agent repo \`$name\`: \`$hub\` is not a git repo (ignored)."
                continue
            fi ;;
        *)
            hub="$STORE/$name"; kind=clone
            if [ ! -d "$hub/.git" ]; then
                if ! net git clone --quiet --filter=blob:none --sparse "$src" "$hub" 2>/dev/null; then
                    rm -rf "$hub"
                    note "Agent repo \`$name\` unreachable: clone failed."
                    continue
                fi
                record_check "$name"
            fi ;;
    esac
    names+=("$name"); hubs+=("$hub"); kinds+=("$kind")
    update_hub "$name" "$hub" "$kind"
done

count=${#names[@]}
if [ "$count" -eq 0 ]; then
    [ -z "$notes" ] || printf '# Agent repos: to report to the user\n\n%s' "$notes" > "$CONTEXT"
    exit 0
fi

# --- 2. Missing agents for the repos of the launched project ---------------

repo_name() { # <repo folder>
    local url
    url="$(git -C "$1" remote get-url origin 2>/dev/null)" || url=""
    if [ -n "$url" ]; then
        url=${url%/}; url=${url%.git}; url=${url##*/}; url=${url##*:}
        printf '%s\n' "$url"
    else
        basename "$1"
    fi
}

# Looks for <repo>.md in the agent repos: first in the project named like the
# launch folder, then in any project.
# Prints "<hub index> <project>".
find_agent() { # <repo>
    local repo=$1 i match
    for (( i = 0; i < count; i++ )); do
        has_head "${hubs[$i]}" || continue
        if git -C "${hubs[$i]}" cat-file -e "HEAD:$PROJECT/agents/$repo.md" 2>/dev/null; then
            echo "$i $PROJECT"; return 0
        fi
    done
    for (( i = 0; i < count; i++ )); do
        has_head "${hubs[$i]}" || continue
        match="$(git -C "${hubs[$i]}" ls-tree -r --name-only HEAD |
            awk -F/ -v f="$repo.md" 'NF == 3 && $2 == "agents" && $3 == f { print $1; exit }')"
        if [ -n "$match" ]; then echo "$i $match"; return 0; fi
    done
    return 1
}

repos=()
if [ "$(git -C "$LAUNCH" rev-parse --show-toplevel 2>/dev/null)" = "$LAUNCH" ]; then
    repos+=("$LAUNCH")
else
    for d in "$LAUNCH"/*/; do
        [ -e "${d}.git" ] && repos+=("${d%/}")
    done
fi

for dir in ${repos[@]+"${repos[@]}"}; do
    repo="$(repo_name "$dir")"
    link="$AGENTS/$repo.md"
    [ -e "$link" ] && continue
    [ -f "$LAUNCH/.claude/agents/$repo.md" ] && continue
    found="$(find_agent "$repo")" || continue
    i=${found%% *}; project=${found#* }
    checkout_project "${hubs[$i]}" "${kinds[$i]}" "$project"
    target="${hubs[$i]}/$project/agents/$repo.md"
    [ -f "$target" ] || continue
    # $link does not exist here, or is a broken link: replace it
    ln -sfn "$target" "$link"
    note "Agent \`$repo\` fetched from agent repo \`${names[$i]}\` (project \`$project\`)."
done

# --- 3. Context of the launched project -------------------------------------

context=""
for (( i = 0; i < count; i++ )); do
    has_head "${hubs[$i]}" || continue
    git -C "${hubs[$i]}" cat-file -e "HEAD:$PROJECT/CLAUDE.md" 2>/dev/null || continue
    checkout_project "${hubs[$i]}" "${kinds[$i]}" "$PROJECT"
    file="${hubs[$i]}/$PROJECT/CLAUDE.md"
    [ -f "$file" ] || continue
    context="# Context of project \`$PROJECT\` (\`$file\`)"$'\n\n'"$(cat "$file")"$'\n'
    break
done

{
    if [ -n "$notes" ]; then
        printf '# Agent repos: to report to the user, in one or two lines\n\n%s\n' "$notes"
    fi
    [ -z "$context" ] || printf '%s' "$context"
} > "$CONTEXT"
[ -s "$CONTEXT" ] || rm -f "$CONTEXT"
exit 0
