# GitHub's actions-runner image plus what jobs written for GitHub-hosted
# runners expect and the base image lacks: build tools, Go, Node, pnpm, common
# CLI tools, PostgreSQL (server, client and contrib extensions), Google Chrome
# and Playwright's Chromium dependencies, a UTF-8 locale and /run/lock.
ARG RUNNER_VERSION=2.338.2
FROM ghcr.io/actions/actions-runner:${RUNNER_VERSION}

USER root
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG POSTGRES_MAJOR=18
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg lsb-release \
 && install -d /usr/share/postgresql-common/pgdg /usr/share/keyrings \
 && curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc \
      -o /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc \
 && echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt $(lsb_release -cs)-pgdg main" \
      > /etc/apt/sources.list.d/pgdg.list \
 && curl -fsSL https://dl.google.com/linux/linux_signing_key.pub \
      | gpg --dearmor -o /usr/share/keyrings/google-chrome.gpg \
 && echo "deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" \
      > /etc/apt/sources.list.d/google-chrome.list \
 && printf 'repo_add_once="false"\nrepo_reenable_on_distupgrade="false"\n' \
      > /etc/default/google-chrome \
 && apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential pkg-config libssl-dev git git-lfs wget jq \
      zip unzip xz-utils zstd bzip2 rsync file tzdata locales \
      openssh-client netcat-openbsd dnsutils iputils-ping sqlite3 python3 python3-venv python3-pip \
      "postgresql-${POSTGRES_MAJOR}" "postgresql-client-${POSTGRES_MAJOR}" \
      # Google Chrome plus what Playwright's Chromium loads, and a virtual display for headed runs.
      google-chrome-stable \
      libasound2t64 libatk-bridge2.0-0t64 libatk1.0-0t64 libatspi2.0-0t64 \
      libcairo2 libcups2t64 libdbus-1-3 libdrm2 libgbm1 libglib2.0-0t64 \
      libnspr4 libnss3 libpango-1.0-0 libx11-6 libxcb1 libxcomposite1 \
      libxdamage1 libxext6 libxfixes3 libxkbcommon0 libxrandr2 \
      libfontconfig1 libfreetype6 fonts-liberation fonts-noto-color-emoji \
      fonts-freefont-ttf fonts-ipafont-gothic fonts-tlwg-loma-otf \
      fonts-unifont fonts-wqy-zenhei xfonts-cyrillic xfonts-scalable xvfb \
 && if [ -d "/etc/postgresql/${POSTGRES_MAJOR}/main" ]; then pg_dropcluster "${POSTGRES_MAJOR}" main; fi \
 && test -x "/usr/lib/postgresql/${POSTGRES_MAJOR}/bin/initdb" \
 && test -f "/usr/share/postgresql/${POSTGRES_MAJOR}/extension/btree_gist.control" \
 && test -f "/usr/share/postgresql/${POSTGRES_MAJOR}/extension/pg_trgm.control" \
 && test -x /usr/bin/google-chrome \
 && rm -rf /var/lib/apt/lists/* \
 # Go, as hosted runners have it (mise's go: backend and others build with it):
 # the current release, since the image is rebuilt weekly.
 && go=$(curl -fsSL 'https://go.dev/VERSION?m=text' | head -1) \
 && curl -fsSL "https://go.dev/dl/$go.linux-amd64.tar.gz" | tar -C /usr/local -xz \
 && ln -s /usr/local/go/bin/go /usr/local/go/bin/gofmt /usr/local/bin/ \
 # /var/lock points at /run/lock, which a booted Ubuntu creates and a
 # container does not.
 && install -d -m 1777 /run/lock

# Node in /opt/hostedtoolcache (outside /home/runner/_work, which ARC mounts an
# emptyDir over) so actions/setup-node hits the local tool cache without
# downloading, plus pnpm on PATH. Rebuilt weekly for current patch releases.
ARG NODE_MAJOR=26
RUN node_tag=$(curl -fsSL https://nodejs.org/dist/index.json \
      | jq -er --arg m "v${NODE_MAJOR}." '[.[] | select(.version | startswith($m))][0].version') \
 && node_ver="${node_tag#v}" \
 && node_dir="/opt/hostedtoolcache/node/${node_ver}/x64" \
 && install -d "$node_dir" \
 && curl -fsSL "https://nodejs.org/dist/${node_tag}/node-${node_tag}-linux-x64.tar.xz" \
      | tar -C "$node_dir" --strip-components=1 -xJ \
 && touch "/opt/hostedtoolcache/node/${node_ver}/x64.complete" \
 && ln -s "${node_dir}/bin/node" "${node_dir}/bin/npm" "${node_dir}/bin/npx" /usr/local/bin/ \
 && npm install -g --prefix /usr/local --cache /tmp/npm-cache pnpm \
 && rm -rf /tmp/npm-cache \
 && chown -R runner:runner /opt/hostedtoolcache \
 && node --version && pnpm --version

# Docker Compose, as hosted runners have it (the base image has only buildx).
ARG COMPOSE_VERSION=5.8.0
RUN curl -fsSL "https://github.com/docker/compose/releases/download/v${COMPOSE_VERSION}/docker-compose-linux-x86_64" \
      -o /usr/local/lib/docker/cli-plugins/docker-compose \
 && chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache \
    RUNNER_TOOL_CACHE=/opt/hostedtoolcache

USER runner

# Rust, as hosted runners have it: rustup and the current stable toolchain
# with rustfmt and clippy, in the runner's home (the image is rebuilt weekly,
# so stable stays current; jobs pinning another toolchain still get it from
# rustup).
RUN curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs \
      | sh -s -- -y --no-modify-path --profile minimal --default-toolchain stable \
          --component rustfmt,clippy
ENV PATH=/home/runner/.cargo/bin:$PATH
