# Changelog

What changes for claude-docker users, from newest to oldest. Behavior
changes, those that require an action or may surprise you after a
`git pull`, are at the top of each entry.

## 2026-12-16

### Behavior changes

- **English**: the documentation, the scripts' messages, the comments and
  the global rules given to Claude (`config/CLAUDE.md`) are now in English.
  Settings and variable names do not change. The image is rebuilt by itself
  on the next launch (the `dockerfile` comments changed).

### New

- **claude-docker updates**: at launch, at most once a day, the script
  offers to fetch the new commits of this repo (`y` / `n` / `d` to stop
  asking). Can be disabled with `CLAUDE_DOCKER_UPDATE_CHECK=0` in `.env`.
  See "Updating claude-docker" in the README.
- **Extra folders**: this repo's `mounts` file (template:
  `mounts.template`) lists folders of your machine to mount in the
  container, in `/mnt/<name>` by default or at the chosen place, read-only
  with `:ro`. See "Extra folders" in the README.
- **`claude-docker --gpu`** (or `CLAUDE_DOCKER_GPU` in `.env`): GPU access,
  for 3D rendering or compute. NVIDIA (Linux with NVIDIA Container Toolkit,
  Windows with Docker Desktop WSL2), or Intel/AMD with `--gpu=dri` on Linux.
  No effect on macOS. See "GPU" in the README.

## 2026-12-04

### Behavior changes

- **Image**: now contains the Docker client, Compose v2 and Buildx. The
  image is rebuilt by itself on the first launch.

### New

- **`claude-docker --docker`** (or `CLAUDE_DOCKER_HOST_DOCKER=1` in
  `.env`): mounts the host's Docker socket and runs the container on the
  host network, so that Claude can use `docker` and `docker compose` on the
  project. Equivalent to root access to your machine: read "Host Docker" in
  the README before enabling it.

## 2026-11-27

### Behavior changes

- **Push**: every `git push` and every PR merge now asks for your approval
  in the terminal, through a hook, whatever the permission mode. A push
  started from a script or a tool is refused, whatever path `git` is called
  through (`/usr/bin/git`, `sudo git`).
- **Push exceptions**: a repo's `CLAUDE.md` can no longer allow a push. Use
  `CLAUDE_PUSH_ALLOW=repo:branch` in `.env` (e.g. `api:claude/*`).
- **`sudo`**: Claude has passwordless `sudo` in the container.
  `claude-docker --no-sudo` starts a session without `sudo` or privileges.
- **SSH key**: `ssh/` is mounted read-only. If your `ssh/config` predates
  this, delete it and run `setup-ssh-key.sh` again (the key is kept).
- **Claude Code updates**: they no longer happen in the container, nor with
  `--rebuild`. The versions of Claude Code and `mise` are pinned at the top
  of the `dockerfile`; change them there to update.
- **Rebuild**: the image is rebuilt by itself on the first launch after a
  change of the `dockerfile`.
- **Agent repos**: the sync is done by a script before Claude starts, no
  longer by Claude itself. `state.tsv` changes format (old dates are
  ignored, a check is done again).

### Added

- `mise` in the image: languages and tools installed without root, kept in
  the `claude-tools` volume.
- `.claude-docker/packages` in a project: `apt` packages installed in a
  derived image. `claude-docker --clean` removes these images.
- Warnings at launch for badly written `.env` settings;
  `CLAUDE_DOCKER_ENV_FILE` to use another file.
- Tests (`tests/`) and GitHub Actions CI.
- `scripts/update-versions.sh` and a weekly workflow that opens a PR when a
  new version of Claude Code or `mise` exists.
- MIT license.

### Fixed

- The build failed on macOS (GID 20 already taken in Debian).
- `--rebuild` reused the cache and reinstalled nothing.
- Piped input (`echo … | claude-docker -p`) was not passed on.
- Linux capabilities of the container reduced, number of processes limited.
- The README describes what the container does not protect: project mounted
  read-write, open network, shared volumes.
