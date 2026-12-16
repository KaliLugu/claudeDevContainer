# Claude Code CLI in a general-purpose container
FROM debian:bookworm-slim

# Installed versions. To update: change them here, the image is rebuilt
# on the next launch. mise checksums: SHASUMS256.txt of the release,
# https://github.com/jdx/mise/releases
ARG CLAUDE_VERSION=2.1.332
ARG MISE_VERSION=v2026.11.14
ARG MISE_SHA256_AMD64=6fa596291e9758106f761fea4f8e7fac6c3e7ff4714d5c0b9a76e16068db14f6
ARG MISE_SHA256_ARM64=7bd3b2d5ffff077a7662ba186c09600e5b40c1eee9df0c264ed67642ce0a8698

# Basic tools Claude Code needs (git, search, network)
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        jq \
        openssh-client \
        ripgrep \
        less \
        procps \
        sudo \
        unzip \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Docker client, Compose v2 and Buildx (official Docker repository), no daemon:
# they talk to the host's Docker when claude-docker --docker mounts its socket
RUN install -m 0755 -d /etc/apt/keyrings \
    && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
    && chmod a+r /etc/apt/keyrings/docker.asc \
    && . /etc/os-release \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian ${VERSION_CODENAME} stable" \
        > /etc/apt/sources.list.d/docker.list \
    && apt-get update && apt-get install -y --no-install-recommends \
        docker-ce-cli \
        docker-compose-plugin \
        docker-buildx-plugin \
    && rm -rf /var/lib/apt/lists/*

# /usr/bin/git becomes a relay to the push-control wrapper
# (config/managed/bin/git) when it is mounted. The real git stays in
# /usr/lib/git-core; the dpkg diversion survives a package upgrade.
RUN dpkg-divert --local --rename --add /usr/bin/git \
    && printf '%s\n' '#!/bin/sh' \
        '[ -f /etc/claude-code/bin/git ] && exec bash /etc/claude-code/bin/git "$@"' \
        'exec /usr/lib/git-core/git "$@"' > /usr/bin/git \
    && chmod 755 /usr/bin/git

# Non-root user (UID/GID adjustable to match the host's)
ARG USERNAME=dev
ARG UID=1000
ARG GID=1000
RUN (getent group ${GID} >/dev/null || groupadd -g ${GID} ${USERNAME}) \
    && useradd -m -u ${UID} -g ${GID} -s /bin/bash ${USERNAME} \
    && echo "${USERNAME} ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/${USERNAME} \
    && chmod 0440 /etc/sudoers.d/${USERNAME}

USER ${USERNAME}
ENV HOME=/home/${USERNAME}
ENV PATH=${HOME}/.local/bin:${PATH}

# All Claude config (session, settings, history) in a single folder,
# mounted as a volume to keep it between launches
ENV CLAUDE_CONFIG_DIR=${HOME}/.claude
RUN mkdir -p ${CLAUDE_CONFIG_DIR}

# The Claude Code version is pinned by CLAUDE_VERSION
ENV DISABLE_AUTOUPDATER=1

# Official native installer, at the pinned version
RUN curl -fsSL https://claude.ai/install.sh | bash -s -- "${CLAUDE_VERSION}"

# mise: languages and tools installed without root, kept in a volume
ENV MISE_DATA_DIR=${HOME}/.local/share/mise
ENV MISE_GLOBAL_CONFIG_FILE=${MISE_DATA_DIR}/config.toml \
    MISE_TRUSTED_CONFIG_PATHS=/ \
    MISE_YES=1 \
    MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS=node,python,ruby,go,java \
    PATH=${MISE_DATA_DIR}/shims:${PATH}
RUN case "$(dpkg --print-architecture)" in \
        amd64) arch=x64; sum=${MISE_SHA256_AMD64} ;; \
        arm64) arch=arm64; sum=${MISE_SHA256_ARM64} ;; \
        *) echo "unsupported architecture for mise" >&2; exit 1 ;; \
    esac \
    && mkdir -p ${HOME}/.local/bin ${MISE_DATA_DIR} \
    && curl -fsSL -o ${HOME}/.local/bin/mise \
        "https://github.com/jdx/mise/releases/download/${MISE_VERSION}/mise-${MISE_VERSION}-linux-${arch}" \
    && echo "${sum}  ${HOME}/.local/bin/mise" | sha256sum -c - \
    && chmod +x ${HOME}/.local/bin/mise

WORKDIR /workspace

CMD ["claude"]
