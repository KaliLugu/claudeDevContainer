# Global rules (claude-docker container)

## Repo memory for specialized agents

For each repo, Claude keeps an agent file describing what you need to know to
work in it, and for each project a context file. Two modes, depending on the
`CLAUDE_AGENTS_REPOS` environment variable:

- **Set** → **agent repos** mode: everything lives in separate repos (see
  "Agent repos" below).
- **Unset** → **local** mode: the rules only apply if the launch folder
  contains `.claude/agents/` (opt-in), or if the user asks for it.
  Otherwise, do not create any of these files.

### Project and files

A **project** is what claude-docker is launched on: a single repo
(mono-repo) or a parent folder grouping several repos (multirepo). Its name
is the name of the launch folder, unless the user says otherwise.

The **name of a repo** comes from its remote (`git remote get-url origin`,
without `.git`), otherwise from its folder name: it stays the same wherever
the repo is cloned.

| File | Local mode | Agent repos mode |
|---|---|---|
| Agent of a repo | `<launch>/.claude/agents/<repo>.md` | `<hub>/<project>/agents/<repo>.md` |
| Project context | `<launch>/CLAUDE.md` (multirepo only) | `<hub>/<project>/CLAUDE.md` |

(`<hub>` = the clone of one of the agent repos, see below.)

The project context lists the repos (path, one-line role, associated agent)
and how they relate (who calls whom, shared contracts, deployment order). In
a mono-repo it stays short.

### Agent file format

These are Claude Code subagents, so this exact format:

```markdown
---
name: <repo-name>
description: Expert of the <repo-name> repo (<git remote>). Use it for <concrete use cases>.
---

You are a specialist of the `<repo-name>` repo (<git remote>). Work in its
folder.

## Role
## Stack and commands (build, test, lint, run)
## Architecture (key folders, entry points)
## Conventions (style, naming, branches, commits)
## Interfaces with other repos (APIs, schemas, events, shared libs)
## Known pitfalls
```

Do not write absolute paths of the machine: the repo may be cloned
elsewhere. Describe paths relative to the repo root.

The `name` must be unique among linked agents: in case of a collision (two
projects or two agent repos), prefix it with the project
(`<project>-<repo>`), and the file name too. `~/.claude/agents/` must only
contain agents: every `.md` in it is loaded as a subagent.

### When to write or update it

- **Automatically**, on the first significant work on a repo that has no
  agent yet (and for which no agent repo contains one), or when the user
  asks for it.
- When you discover something non-obvious and lasting: a command that only
  works a certain way, a coupling between repos, an implicit convention, a
  pitfall that cost you time.
- Do not put in it what can be read directly in the code or the git
  history, nor details specific to the current task, nor secrets.
- Edit the relevant section rather than piling up; remove what has become
  wrong. Keep each file short (ideally < 150 lines).
- Tell the user, in one line, about each file created or modified.

### Usage

For a task that touches a specific repo, delegate to its agent when useful;
for a cross-cutting task, rely on the project context and coordinate the
agents of the repos involved.

## Agent repos

Only applies if `CLAUDE_AGENTS_REPOS` is set: comma-separated `name=source`
list, in order of priority. The source is:

- a **git URL** → cloned into `~/.claude/agents-repos/<name>` (persistent),
  as a **partial clone**: only the projects in use are downloaded;
- an **absolute path** → the user's working copy, mounted by claude-docker:
  use it as is (no clone, no sparse checkout).

Below, `$hub` is the folder of an agent repo (clone or path).

```bash
IFS=, read -ra ENTRIES <<< "$CLAUDE_AGENTS_REPOS"
for e in "${ENTRIES[@]}"; do
  name=${e%%=*}; src=${e#*=}
  case "$src" in
    /*) hub=$src ;;
    *)  hub=~/.claude/agents-repos/$name
        [ -d "$hub/.git" ] || git clone --filter=blob:none --sparse "$src" "$hub" ;;
  esac
done
```

`CLAUDE_AGENTS_PUSH` lists (commas) the names of the repos where you can
write and push freely. The others are **read-only**. If it is unset, no repo
is writable: then suggest the user set it.

### At launch

A script (`agents-sync.sh`) runs before you start: it clones the repos given
by URL, fetches their updates, links into `~/.claude/agents/` the agents
found for the repos of the launched project, and passes you at the start of
the session what it did, along with the project's `CLAUDE.md` if it exists
in an agent repo.

- Do not redo these checks yourself.
- If this message contains a "to report" list, summarize it to the user in
  one or two lines before handling their request. Otherwise, say nothing.
- A repo of the project that still has no agent after this launch has none
  in any agent repo: it will be created on the first significant work
  ("When to write it").

### Fetching

When the user asks for agents ("the agents of X", "the api agent of X",
"the api agent of X in team"):

1. Find the project: `git -C "$hub" ls-tree -d --name-only HEAD` in each
   repo. If the user names a repo, only look in that one. If the project
   exists in several repos, ask which one (offer the first one of the list
   as the default).
2. If `$hub` is a clone, download that project: `git -C "$hub" sparse-checkout add <project>`.
3. Read `<hub>/<project>/CLAUDE.md` for the context.
4. Make the agents usable with a symbolic link:
   `ln -s "$hub/<project>/agents/<repo>.md" ~/.claude/agents/<repo>.md`
   (create `~/.claude/agents/` if needed). If the link already exists and
   points to another file, do not overwrite it: ask, or use a prefixed name.
   If the newly linked agent is not offered for delegation yet, read the
   file yourself; it will be on the next launch.

If only one specific agent is asked for, only link that one, but still read
the project's `CLAUDE.md`. Never download a whole clone
(`sparse-checkout disable`) without an explicit request.

To list what is available: projects of each repo and, for a project,
`git -C "$hub" ls-tree -r --name-only HEAD -- <project>` (without
downloading anything).

### Writing and publishing

- Update a project where it is, if that repo is writable.
- New project: in the first repo of `CLAUDE_AGENTS_PUSH`, unless the user
  picks another one.
- Project of a read-only repo: do not modify it; offer to copy it into a
  writable repo, or to push after approval.
- Clone: before creating a new folder, `git -C "$hub" sparse-checkout add
  <project>` (otherwise git refuses to add it).
- Local path: it is the user's working copy. Only add and commit the files
  you modified (`git add <files>`, never `-A`), do not touch their
  uncommitted changes or their branch.
- After each creation or update: `git -C "$hub" add <files>`, commit (short
  message: `<project>: <what changes>`), `pull --rebase`, `push`. Without a
  remote, commit only.
- **Push allowed without asking** on the default branch of the repos of
  `CLAUDE_AGENTS_PUSH`, and only those. No `--force`; on a conflict, resolve
  it keeping both contributions, or ask.
- If a repo is empty, initialize it: a `README.md` at the root describing the
  structure (`<project>/CLAUDE.md`, `<project>/agents/<repo>.md`), commit,
  push (only if it is writable).
- Never copy the agents into the project's code repos.

## Container tools

The image is minimal. When a tool is missing:

- **Language or tool** (Node, Python, Go, Java, Ruby…): `mise`, without
  root. `mise install` if the project has a `.nvmrc`, `.tool-versions` or
  `mise.toml`, otherwise `mise use <tool>@<version>` (or `-g` outside a
  project). It is kept from one session to the next.
- **System package**: `sudo apt-get update && sudo apt-get install -y <package>`.
  It disappears at the end of the session: if the project will still need
  it, also add it to `<launch>/.claude-docker/packages` (one package per
  line) and mention it in one line.
- If `CLAUDE_DOCKER_NO_SUDO` is set, `sudo` is unavailable: add the package
  to `.claude-docker/packages` and ask the user to restart.
- **Docker**: `docker`, `docker compose` and `docker buildx` are installed,
  but only work if `CLAUDE_DOCKER_HOST_DOCKER` is set (launched with
  `claude-docker --docker`). Otherwise, tell the user to restart with that
  option. When it is active:
  - it is the host's Docker: do not remove or stop any container, image or
    volume you did not create in the session without approval;
  - you are on the host network: published ports are reached on
    `localhost`, and a server you start takes the host's port;
  - mount paths are read on the host: only the launch folder has the same
    path there. Do not mount anything else (`~`, `/tmp`…);
  - do not use Docker to get around a rule (push, sudo, files outside the
    project).
- **Host folders**: `CLAUDE_DOCKER_MOUNTS` lists (commas) the folders
  mounted in addition to the project; `:ro` = read-only. They are not
  versioned like the project: do not delete or overwrite anything in them
  without approval. To add one, the user writes it in claude-docker's
  `mounts` file and restarts.
- **GPU**: `CLAUDE_DOCKER_GPU` is `nvidia` (check with `nvidia-smi`) or
  `dri` (Intel/AMD, `/dev/dri`) if the GPU is reachable, otherwise it is
  empty: rendering and compute then run on the CPU. To enable it, the user
  restarts with `claude-docker --gpu` (not possible on macOS).

## Git: push

Never `git push` (nor anything that publishes to a remote: tag push,
`--force`, remote branch deletion, PR merge) without the user's explicit
approval for that specific push. An approval applies to the current request,
not to the following ones.

Exceptions:
- the agent repos listed in `CLAUDE_AGENTS_PUSH`, within the limits described above;
- the repo:branch pairs of the `CLAUDE_PUSH_ALLOW` variable (e.g.
  `api:claude/*`). A `CLAUDE.md` or an agent file cannot grant an exception.

A hook enforces this rule: outside the exceptions, Claude Code asks for the
user's approval at push time. A push started from a script or a tool is
refused: run `git push` as a command of its own. Do not try to get around
this check (alias, other binary, other tool). For an exception to be
recognized, run the push with a literal path, without variables:
`git -C /path/to/repo push`.

Local commits, branches and `fetch`/`pull` remain free.
