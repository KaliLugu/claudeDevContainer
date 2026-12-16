# claude-docker

Claude Code in a Docker container, launched from any folder, which becomes
the working project.

## Requirements

- Docker
- fish or bash (for the shell function; the script also works on its own)
- A Claude Code token: `claude setup-token` on a machine where Claude is installed

## Installation

```bash
git clone <this-repo> ~/claude-docker
cd ~/claude-docker
cp .env.template .env        # then fill in CLAUDE_CODE_OAUTH_TOKEN
./install-fish.sh            # or: ./install-bash.sh
```

`install-fish.sh` installs:

- `~/.config/fish/functions/claude-docker.fish` (link to `fish/claude-docker.fish`)
- `~/.config/fish/conf.d/claude-docker.fish`: sets `CLAUDE_DOCKER_REPO` and the `clauded` abbreviation

`install-bash.sh` adds to `~/.bashrc` a block that sets `CLAUDE_DOCKER_REPO`
and sources `bash/claude-docker.bash` (`claude-docker` function + `clauded`
alias). Safe to run again: the existing block is replaced.

Open a new shell.

## Usage

```fish
cd ~/projects/my-project
claude-docker                # or: clauded
claude-docker --continue     # arguments are passed to claude
claude-docker --rebuild      # rebuilds the image without cache (up-to-date Debian packages)
                             # (the image is also rebuilt by itself when the dockerfile changes)
claude-docker --no-sudo      # session without sudo or privileges (see Tools)
claude-docker --docker       # host Docker and Compose, host network (see Host Docker)
claude-docker --gpu          # GPU access, for 3D rendering (see GPU)
claude-docker --clean        # removes the project package images (see Tools)
echo "summarize this repo" | claude-docker -p    # piped input is passed on
```

Without the shell function: `~/claude-docker/bin/claude-docker`.

### Windows (PowerShell + Docker Desktop)

Requirement: Docker Desktop running, in *Linux containers* mode.

```powershell
git clone <this-repo> $HOME\claude-docker
cd $HOME\claude-docker
Copy-Item .env.template .env          # then fill in CLAUDE_CODE_OAUTH_TOKEN
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned   # once

cd C:\path\to\my-project
& $HOME\claude-docker\bin\claude-docker.ps1            # same options: --rebuild, --continue…
```

To have the `claude-docker` command everywhere, add to your profile
(`notepad $PROFILE`):

```powershell
function claude-docker { & "$HOME\claude-docker\bin\claude-docker.ps1" @args }
```

The project `C:\Users\me\project` is mounted in the container as
`/c/Users/me/project`. Mounts from NTFS are slower than on Linux; for large
projects, prefer WSL2 with the bash script.

On native Windows, the dedicated SSH key and agent repos given by a local
path are not supported (agent repos by git URL work): to get everything, use
WSL2 with the bash script.

### What the launch does

| Item | Detail |
|---|---|
| Image | `claude-code`, built on the first launch with your UID/GID (created files belong to you) |
| Project | the current folder, mounted **at the same path** as on the host (Claude history separate per project) |
| Claude config | Docker volume `claude-config` → `/home/dev/.claude` (session, settings, history kept) |
| Tools | Docker volume `claude-tools` → `~/.local/share/mise` (languages installed by `mise`, kept) |
| Project packages | `.claude-docker/packages` of the current folder, installed in a derived image |
| Global rules | `config/CLAUDE.md` mounted read-only as `~/.claude/CLAUDE.md` |
| Enforced settings | `config/managed/` mounted read-only as `/etc/claude-code` (push control hook) |
| SSH key | `ssh/` mounted read-only as `~/.ssh` if it contains a key (`setup-ssh-key.sh`) |
| Agent repos | those of `CLAUDE_AGENTS_REPOS` given by a local path, mounted at the same path |
| Secrets | the repo's `.env` passed with `--env-file` |
| Host Docker | with `--docker` only: Docker socket mounted, host network (see below) |
| Extra folders | those of this repo's `mounts` file, in `/mnt/<name>` by default (see Extra folders) |
| GPU | with `--gpu` only (see GPU) |

### What the container protects, and what it does not

During the session, Claude only sees the current folder, the mounted agent
repos and the folders listed in `mounts`: it can neither read nor modify the
rest of the machine.

Four limits to know:

- **The project is mounted read-write, `.git` included.** What Claude writes
  there will run on your machine if you run it: a git hook, a `package.json`
  script, a `Makefile`, a `.husky/` file. Review the diff (`git status`,
  `git diff`, and `.git/hooks` when in doubt) before running anything after
  an unattended session.
- **The network is open.** What runs in the container can reach the
  Internet, and so exfiltrate the project code, the Claude token and the
  dedicated SSH key. Give that key as few rights as possible.
- **The `claude-config` and `claude-tools` volumes are shared** between all
  your projects: what one session leaves there is seen by the next ones.
  `CLAUDE_DOCKER_CONFIG_VOLUME` and `CLAUDE_DOCKER_TOOLS_VOLUME` let you use
  other ones for a sensitive project.
- **`--docker` lifts the isolation.** With the host's Docker socket, Claude
  can reach the whole machine (see Host Docker). Without this option, the
  container has no access to Docker.

Optional variables: `CLAUDE_DOCKER_IMAGE`, `CLAUDE_DOCKER_CONFIG_VOLUME`,
`CLAUDE_DOCKER_TOOLS_VOLUME`, `CLAUDE_DOCKER_HOST_DOCKER` and
`CLAUDE_DOCKER_SOCKET` (see Host Docker), `CLAUDE_DOCKER_GPU` (see GPU),
`CLAUDE_DOCKER_MOUNTS_FILE` (see Extra folders), `CLAUDE_DOCKER_ENV_FILE`
(a file other than `.env`), `CLAUDE_DOCKER_UPDATE_CHECK` (see Updating
claude-docker).

At launch, the script reports on the terminal the `.env` settings it does
not understand (malformed entry, quotes, unknown repo name, empty token),
then goes on.

## Updating claude-docker

At launch, at most once a day, the script checks whether this repo is behind
its remote (`git fetch` of the upstream branch). If it is:

```
claude-docker: an update is available (3 new commit(s) on origin/master).
Update now? [y]es / [n]o / [d]on't ask again:
```

- **`y`**: `git pull --ff-only`, then the session starts with the new
  version. Then read [CHANGELOG.md](CHANGELOG.md). If the pull fails (local
  changes, diverged branch), it is reported and the session starts with the
  current version.
- **`n`** (or Enter): the session starts; the question comes back the next
  day.
- **`d`**: never asked again. Delete `.update-check` in this repo to bring
  the question back.

Nothing is asked outside a terminal (`-p`, piped input), if the network or
the forge does not answer (the fetch waits for neither passphrase nor
credentials), or if `CLAUDE_DOCKER_UPDATE_CHECK=0` is in `.env` or the
environment.

## Versions

The versions of Claude Code and `mise` are pinned at the top of the
`dockerfile` (`CLAUDE_VERSION`, `MISE_VERSION`): two builds give the same
image, and the `mise` binary is verified by its SHA-256 checksum. Claude Code
does not update itself in the container.

To update:

```bash
scripts/update-versions.sh           # writes the latest versions and checksums
scripts/update-versions.sh --check   # only says whether there are new ones
```

The image is rebuilt on the next launch. On GitHub, a weekly workflow
(`.github/workflows/update-versions.yml`) runs this script, tests the image
and opens a PR. It has to be allowed once: *Settings → Actions → General →
Allow GitHub Actions to create and approve pull requests*.

To try another Claude Code version without touching the file:

```bash
CLAUDE_DOCKER_CLAUDE_VERSION=latest claude-docker --rebuild
```

The CI's GitHub actions are pinned by commit hash; Dependabot offers their
updates.

Update PRs (actions, image versions) request a review from the accounts
listed in `.github/CODEOWNERS`.

The `debian:bookworm-slim` base image is not pinned, so that it keeps
receiving security fixes on each `--rebuild`.

## Tools

The base image is deliberately small. Claude adds what it needs in three
ways:

| Need | How | Lifetime |
|---|---|---|
| Language or tool (Node, Python, Go, Java, Ruby…) | `mise use node@22`, without root. The project's `.nvmrc`, `.tool-versions` and `mise.toml` are read: `mise install` | `claude-tools` volume, shared between projects |
| System package the project always needs | a line in the project's `.claude-docker/packages` (one `apt` package per line, `#` for comments) | derived image, rebuilt when the list changes; applied on the next launch |
| One-off try | `sudo apt-get install …` | until the container exits |

`sudo` needs no password. Linux capabilities are reduced to those used by
`sudo` and `apt` (no `ping` or raw sockets, for example).

`claude-docker --no-sudo` starts a session without `sudo` or any capability
(`no-new-privileges`): `mise` and the project packages remain available. Use
it when Claude runs unattended.

Each version of the list gives a `claude-code-pkg:<hash>` image; old ones
stay on disk. `claude-docker --clean` removes them all: the project's one is
rebuilt on its next launch.

On native Windows, `.claude-docker/packages` and `--clean` are not
supported.


## Host Docker

The image contains the `docker` client, Compose v2 (`docker compose`) and
Buildx, without a daemon. With `claude-docker --docker` (or
`CLAUDE_DOCKER_HOST_DOCKER=1` in `.env` or the environment), Claude uses them
to drive your machine's Docker:

| Item | Detail |
|---|---|
| Socket | the host's `/var/run/docker.sock` mounted at the same place; `dev` is added to the group that owns it. `CLAUDE_DOCKER_SOCKET` (host variable) points to another one, for example rootless Docker's (`$XDG_RUNTIME_DIR/docker.sock`) |
| Network | `--network host`: `localhost` in the container is the host's, so Claude reaches the ports published by `docker compose up` like you do |
| Paths | the project is mounted **at the same path** as on the host: a `./data:/data` mount in a project `compose.yaml` does point to the project folder |

Good to know:

- **It is the equivalent of root access to your machine.** The Docker daemon
  obeys whoever holds the socket: Claude can start a container that mounts
  `/`, read your files outside the project, your personal SSH key, and get
  around the push control and `--no-sudo`. Only enable `--docker` for a
  session you watch, on a trusted project.
- Only the project path is the same on both sides. A mount of a path
  specific to the container (`~/.claude`, `/tmp`…) points to the folder of
  the same name **on the host**.
- The host network applies to Claude's container: a server it starts (port
  3000…) takes your machine's port.
- **Docker Desktop (macOS, Windows)**: the socket is found automatically.
  The host network requires Docker Desktop 4.34 or later and the option
  *Settings → Resources → Network → Enable host networking*; without it,
  `localhost` is Docker Desktop's virtual machine.
- On native Windows, the project is seen as `/c/…` in the container:
  `docker compose` relative mounts may not point to the right place. Use
  WSL2 with the bash script.
- If the socket cannot be found, the script reports it and starts the
  session without Docker.

## Extra folders

To give Claude access to other folders of your machine (3D models, textures,
data…), list them in this repo's `mounts` file:

```bash
cp mounts.template mounts      # ignored by git
```

One entry per line, `source[:destination][:ro]`:

```
~/Models3D                      # → /mnt/Models3D
~/Documents/textures:ro         # → /mnt/textures, read-only
/data/renders:/renders          # → /renders
```

- **source**: path on your machine, absolute, `~/…` or relative to this
  repo. On Windows: `C:\Users\me\Assets`.
- **destination**: absolute path in the container; by default
  `/mnt/<folder name>`. Two sources with the same name need an explicit
  destination for the second one.
- **`:ro`**: read-only. Without it, Claude can modify and delete what is in
  the folder.

Mounts apply to all projects and are taken into account on the next launch.
A missing source or an invalid destination is reported, then skipped. Claude
knows the list of mounted folders (`CLAUDE_DOCKER_MOUNTS` variable). The
file is in this repo, outside the project: Claude cannot add a mount for
itself. `CLAUDE_DOCKER_MOUNTS_FILE` (host variable) points to another file,
for example a list specific to a project.

Paths cannot contain `:`.

## GPU

`claude-docker --gpu` (or `CLAUDE_DOCKER_GPU=all` in `.env`) gives the
container access to the GPU, for 3D rendering (Blender Cycles, OptiX,
Vulkan, OpenGL) or compute (CUDA, PyTorch…).

| Value | GPU | What the host needs |
|---|---|---|
| `--gpu`, `all` or `1` | all NVIDIA GPUs | Linux: NVIDIA driver and [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html). Windows: Docker Desktop with WSL2 and a recent NVIDIA driver |
| `--gpu=0,1` | only these NVIDIA GPUs | same |
| `--gpu=dri` | Intel or AMD (`/dev/dri`, and `/dev/kfd` for ROCm) | Linux only |

- **macOS**: Docker runs in a virtual machine without GPU access (neither
  Metal nor Apple Silicon). The option is reported and ignored; rendering
  runs on the CPU.
- Before the launch, the script checks that the NVIDIA GPU answers;
  otherwise it reports it and starts the session without GPU.
- The tools (Blender, Vulkan or OpenGL libraries…) are not in the image: add
  them to the project, for example `blender` in `.claude-docker/packages`,
  or let Claude install them.
- Test from the container: `nvidia-smi` (NVIDIA) or `ls -l /dev/dri`.

## SSH key dedicated to Claude

So that Claude can clone, `fetch` or `pull` private repos without using your
own key:

```bash
~/claude-docker/setup-ssh-key.sh
```

The script creates `ssh/id_ed25519` in this repo (ignored by git), an
`ssh/config` and a `known_hosts`, then prints the public key. This folder is
mounted as `~/.ssh` in the container on each launch. The script is safe to
run again: it does not overwrite an existing key and prints the public key
again.

Then add the public key on your forge:

- **Deploy key per repo** (recommended): *Settings → Deploy keys*. Leave
  "Allow write access" unchecked if Claude does not need to push to that
  repo.
- **Account key**: *Settings → SSH and GPG keys*. Simpler, but gives access
  to all your repos.

GitHub only accepts a given key as a deploy key on **a single** repo. For
several repos, use the account key (or a GitHub account dedicated to Claude,
invited as a collaborator on the repos you want).

The key has no passphrase (Claude cannot type it): give it as few rights as
possible, and revoke it on the forge if the machine is compromised. To
change it, delete `ssh/` and run the script again.

Test from the container: `ssh -T git@github.com`.

`ssh/` is mounted read-only: host fingerprints are kept in the config volume
(`~/.claude/ssh_known_hosts`). If your `ssh/config` predates this change,
delete it and run the script again (the key is kept).

To sign Claude's commits with your name or a dedicated name, fill in the
`GIT_AUTHOR_*` / `GIT_COMMITTER_*` variables in `.env`.

### Push

A hook (`config/managed/hooks/push-guard.sh`) examines every command Claude
runs. For a `git push` or a PR merge, Claude Code asks for your approval in
the terminal, whatever the permission mode. In non-interactive mode (`-p`),
where nobody can answer, the push is refused.

Two cases go through without asking:

- the agent repos of `CLAUDE_AGENTS_PUSH` (see below);
- the repo:branch pairs of `CLAUDE_PUSH_ALLOW`, in `.env`:
  ```
  CLAUDE_PUSH_ALLOW=api:claude/*,front:claude/*
  ```
  The repo name is the one of its `origin` remote, without `.git`.

Even in these cases, the hook asks for your approval for a `--force`, a
branch deletion, a tag push, an `a:b` refspec or a remote given by URL. The
settings are in `.env` and in a read-only mounted folder: Claude cannot
grant itself an exception.

A second safety net covers the pushes the hook does not see, those started
by a script, a `Makefile` or a tool: in the container, `/usr/bin/git` is
replaced by a relay to a wrapper (`config/managed/bin/git`) that applies the
same rule, including for `sudo git` or an absolute path. A push outside the
exceptions is refused there, except during the command you have just
approved. Consequence: a `!git push` you type in Claude is refused too; ask
Claude to do it, or push from your machine.

What remains out of reach: the real binary still exists in the image
(`/usr/lib/git-core/git`), and a program can talk to the forge without
`git`. Claude cannot call it directly without the hook asking for your
approval, but a script written on purpose would get through. No check made
in the container can prevent it, since the SSH key is readable there. The
strong guarantee is on the forge side: a key without write access
(read-only deploy key), or branch protection on the branches to keep.

## Specialized agents per repo

`config/CLAUDE.md` contains rules that make Claude write, as it works, one
`.md` file per repo describing what you need to know to work in it:
commands, architecture, conventions, interfaces with other repos, pitfalls.
These files use the
[Claude Code subagent](https://docs.claude.com/en/docs/claude-code/sub-agents)
format, so they can be used directly as specialized agents.

Two modes:

- **Local** (default): opt-in per project, the files are written to the
  launch folder if it contains `.claude/agents/`. See below.
- **Agent repos**: if `CLAUDE_AGENTS_REPOS` is set in `.env`, everything is
  stored in one or more separate git repos. See [Agent repos](#agent-repos).

### Mono-repo

```fish
cd ~/projects/my-repo
mkdir -p .claude/agents
claude-docker
```

→ `my-repo/.claude/agents/my-repo.md`

### Multirepo

Launch from the parent folder that groups the repos, so that Claude sees
them all:

```
~/projects/my-platform/           ← launch claude-docker here
├── CLAUDE.md                     ← map of the repos and how they relate
├── .claude/agents/
│   ├── api.md
│   ├── front.md
│   └── infra.md
├── api/                          (git repo)
├── front/                        (git repo)
└── infra/                        (git repo)
```

```fish
cd ~/projects/my-platform
mkdir -p .claude/agents
claude-docker
```

The parent folder is usually not a repo itself: to version and share these
files, use the agent repos mode instead.

To ask for an explicit update:
> Update the api repo agent with what we just learned.

### Agent repos

Your agents and project contexts live in one or more repos separate from
claude-docker: people who use claude-docker do not get them, and your code
repos stay clean. You can combine your personal repo, your team's, someone
else's…

Each agent repo has the same structure, one folder per project:

```
claude-agents/                    (private, preferably)
├── README.md
├── my-platform/
│   ├── CLAUDE.md                 context: repos, roles, relations
│   └── agents/
│       ├── api.md
│       ├── front.md
│       └── infra.md
└── my-repo/
    ├── CLAUDE.md
    └── agents/my-repo.md
```

Setup:

1. Create a repo on your forge (e.g. `claude-agents`), empty or not.
2. Give Claude's SSH key access to each repo: **write** access for those
   where Claude must publish, read access for the others.
3. In `.env`, without spaces or quotes:
   ```
   CLAUDE_AGENTS_REPOS=personal=../claude-agents,team=git@github.com:<team>/agents.git
   CLAUDE_AGENTS_PUSH=personal
   ```
   - `CLAUDE_AGENTS_REPOS`: `name=source` list, the order gives the priority
     when a project exists in several repos. The source is:
     - a **git URL**: Claude clones it in the container
       (`~/.claude/agents-repos/<name>`), downloading only the projects in
       use;
     - a **local path** (relative to this repo, or absolute): your own
       working copy, mounted in the container at the same path. You see and
       edit the agents directly, Claude commits and pushes from it (only its
       own files, never your uncommitted changes).
   - `CLAUDE_AGENTS_PUSH`: the repos where Claude writes and pushes freely;
     the others are read-only.
   - `CLAUDE_AGENTS_CHECK_HOURS` (optional, default 24): delay between two
     update checks.
4. Restart claude-docker.

On each launch, before Claude starts, a script
(`config/managed/agents-sync.sh`):

- **clones** the repos given by URL that are not cloned yet;
- **fetches the updates** of each agent repo if the last check is older than
  `CLAUDE_AGENTS_CHECK_HOURS` hours. A local working copy with uncommitted
  changes is never touched;
- **links the missing agents**: for each git repo of the launched project
  that has no agent yet, it looks in the agent repos and links it;
- **passes on to Claude** what it did and the project's `CLAUDE.md`, through
  a session start hook.

Claude sums up what is new in one or two lines, and says nothing otherwise.
This work no longer uses tokens and no longer depends on the model.

How it works:

- Claude **pushes freely** to the repos of `CLAUDE_AGENTS_PUSH` (default
  branch, no `--force`); it is the only automatic exception to the "no push
  without approval" rule. New projects go into the first one of this list.
  A project of a read-only repo is not modified: Claude offers to copy it
  into a writable repo.
- Fetched agents are linked into `~/.claude/agents/` and become available in
  all projects. Those the script links at launch are available from that
  session on.

Example requests:
> Fetch the agents of my-platform.
> Only fetch the api agent of my-platform in team.
> Which projects are available in my agent repos?

To change the rules, edit `config/CLAUDE.md`; it is taken into account on
the next launch, without rebuilding the image.

## Structure

```
bin/claude-docker         launch script (bash)
bin/claude-docker.ps1     launch script (PowerShell, Windows)
fish/claude-docker.fish   fish function
install-fish.sh           installs the fish function
bash/claude-docker.bash   bash function
install-bash.sh           installs the bash function
setup-ssh-key.sh          creates the SSH key dedicated to Claude
config/CLAUDE.md          global rules mounted in the container
config/managed/           enforced settings, hooks and startup scripts
                          (start.sh, agents-sync.sh), mounted in /etc/claude-code
dockerfile                Claude Code image (Debian + native installer)
.env.template             variables expected in .env
mounts.template           template of the mounts file (extra folders)
tests/                    script tests (run by CI, .github/workflows/ci.yml)
scripts/update-versions.sh  updates the versions pinned in the dockerfile
```

## Tests

```bash
tests/push-guard.test.sh     # push control hook (git, jq)
tests/git-wrapper.test.sh    # git wrapper, run in the container by docker.test.sh
tests/agents-sync.test.sh    # agent repos sync (git)
tests/launcher.test.sh       # launcher: mounts, GPU, update prompt (no Docker)
tests/docker.test.sh         # image build and launch (Docker)
```

GitHub Actions CI runs them on every push, along with `shellcheck` and a
syntax check of the PowerShell script. The PowerShell script is not run by
CI.

## Changes

See [CHANGELOG.md](CHANGELOG.md), to read after a `git pull`.

## License

[MIT](LICENSE).
