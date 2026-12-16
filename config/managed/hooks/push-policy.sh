# shellcheck shell=bash
# Push rule shared by the push-guard.sh hook and the git wrapper
# (config/managed/bin/git). To be sourced.
#
# A push goes through without the user's approval only for:
#   - the agent repos of CLAUDE_AGENTS_PUSH;
#   - the repo:branch pairs of CLAUDE_PUSH_ALLOW (e.g. api:claude/*).

# The real git: the wrapper sets it so it does not call itself
PUSH_GIT="${PUSH_GIT:-git}"

# Marker set by the hook when it asks for the user's approval: as long as it
# exists, the git wrapper lets the pushes of the current command through.
# The hook deletes it at the start of each following command.
PUSH_MARK_DIR="${TMPDIR:-/tmp}/claude-push-guard-$(id -u)"
push_mark_set() { mkdir -p "$PUSH_MARK_DIR" && chmod 700 "$PUSH_MARK_DIR" && : > "$PUSH_MARK_DIR/ask"; }
push_mark_clear() { rm -rf "$PUSH_MARK_DIR"; }
push_mark_present() { [ -e "$PUSH_MARK_DIR/ask" ]; }

# Real absolute path of a folder, empty if it does not exist
real() { (cd "$1" 2>/dev/null && pwd -P); }

# $1 relative to $2; empty if the path contains an unexpanded variable
resolve() {
    local p=$1
    # shellcheck disable=SC2088
    case "$p" in
        *'$'*|*'`'*) return ;;
        '~') p=$HOME ;;
        '~/'*) p="$HOME/${p#\~/}" ;;
    esac
    case "$p" in /*) ;; *) p="$2/$p" ;; esac
    real "$p"
}

in_list() { case ",$2," in *",$1,"*) return 0 ;; esac; return 1; }

# Is repository $1 a writable agent repo?
is_push_hub() {
    local top=$1 entry name src hub
    local IFS=,
    for entry in ${CLAUDE_AGENTS_REPOS:-}; do
        name=${entry%%=*}; src=${entry#*=}
        in_list "$name" "${CLAUDE_AGENTS_PUSH:-}" || continue
        case "$src" in
            /*) hub=$src ;;
            *)  hub="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/agents-repos/$name" ;;
        esac
        [ "$(real "$hub")" = "$top" ] && return 0
    done
    return 1
}

# Is branch $2 of the repo named $1 in CLAUDE_PUSH_ALLOW?
branch_allowed() {
    local repo=$1 branch=$2 entry glob
    local IFS=,
    for entry in ${CLAUDE_PUSH_ALLOW:-}; do
        [ "${entry%%:*}" = "$repo" ] || continue
        glob=${entry#*:}
        # shellcheck disable=SC2254
        case "$branch" in $glob) return 0 ;; esac
    done
    return 1
}

# Analyzes "git push <args>" run from $dir. Returns 0 if allowed.
push_allowed() {
    local dir=$1; shift
    local a remote="" refs="" skip=0 top url repo branch
    for a in "$@"; do
        if [ "$skip" = 1 ]; then skip=0; continue; fi
        case "$a" in
            --force*|--delete|--mirror|--all|--tags|--follow-tags|--prune|--repo*|--receive-pack*|--exec*)
                return 1 ;;
            -o|--push-option) skip=1 ;;
            --*) ;;
            -*) case "$a" in *f*|*d*) return 1 ;; esac ;;
            *:*|+*) return 1 ;;
            *) if [ -z "$remote" ]; then remote=$a; else refs="$refs $a"; fi ;;
        esac
    done

    [ -n "$dir" ] || return 1
    top="$("$PUSH_GIT" -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 1
    top="$(real "$top")"
    # The remote must be a remote configured in the repo, not a URL
    url="$("$PUSH_GIT" -C "$top" remote get-url "${remote:-origin}" 2>/dev/null)" || return 1

    is_push_hub "$top" && return 0

    repo=${url%/}; repo=${repo%.git}; repo=${repo##*/}; repo=${repo##*:}
    if [ -z "$refs" ]; then
        refs="$("$PUSH_GIT" -C "$top" symbolic-ref --short -q HEAD)" || return 1
    fi
    for branch in $refs; do
        if [ "$branch" = HEAD ]; then
            branch="$("$PUSH_GIT" -C "$top" symbolic-ref --short -q HEAD)" || return 1
        fi
        branch_allowed "$repo" "$branch" || return 1
    done
    return 0
}
