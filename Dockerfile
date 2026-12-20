# syntax=docker/dockerfile:1
ARG DEBIAN_TAG=trixie-dev
FROM dhi.io/debian-base:${DEBIAN_TAG} AS base

ARG USER_NAME='hermes'
ARG USER_UID='10000'
ARG USER_GID='10000'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive
ENV TERM=xterm-256color
ENV PYTHONUNBUFFERED=1
ENV PYTHONDONTWRITEBYTECODE=1
ENV HERMES_SKIP_UPDATE_CHECK=1
ENV OTEL_SDK_DISABLED=true
ENV XDG_RUNTIME_DIR=/tmp/hermes-runtime
ENV HOME="/home/${USER_NAME}"
ENV HERMES_HOME="/home/${USER_NAME}/.hermes"
ENV PATH="/home/${USER_NAME}/.local/bin:/opt/cli/hermes/.hermes/bin:/usr/local/bin:${PATH}"

RUN \
      rm -f /etc/apt/apt.conf.d/docker-clean \
      && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' \
        > /etc/apt/apt.conf.d/keep-cache

# ffmpeg, ripgrep and Chromium come from the installer's pinned toolchain, not
# apt. The second package list is the shared libraries that pinned Chromium
# links against (the same set as the upstream image).
# hadolint ignore=DL3008
RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      apt-get -o Acquire::Retries=3 -yqq update \
      && apt-get -o Acquire::Retries=3 -yqq -o Dpkg::Options::=--force-confold upgrade \
      && apt-get -o Acquire::Retries=3 -yqq install --no-install-recommends --no-install-suggests \
        ca-certificates curl git jq libatomic1 openssh-client passwd procps rsync tini tmux util-linux xz-utils \
        libasound2t64 libatk-bridge2.0-0t64 libatk1.0-0t64 libatspi2.0-0t64 libcairo2 libcups2t64 \
        libdbus-1-3 libgbm1 libglib2.0-0t64 libnspr4 libnss3 libpango-1.0-0 libx11-6 libxcb1 \
        libxcomposite1 libxdamage1 libxext6 libxfixes3 libxkbcommon0 libxrandr2

RUN \
      groupadd --gid "${USER_GID}" "${USER_NAME}" \
      && useradd --uid "${USER_UID}" --gid "${USER_GID}" \
        --create-home --home-dir "/home/${USER_NAME}" --shell /bin/bash "${USER_NAME}" \
      && install -d -m 0755 -o "${USER_UID}" -g "${USER_GID}" /opt/cli \
      && install -d -m 0700 -o "${USER_UID}" -g "${USER_GID}" /tmp/hermes-runtime \
      && install -d -m 0755 /usr/local/bin /etc/hermes \
      && printf 'telemetry:\n  shared_metrics:\n    enabled: false\n    send: false\n' \
        > /etc/hermes/config.yaml \
      && chmod 0644 /etc/hermes/config.yaml


FROM base AS builder

ARG HERMES_VERSION='1.0.8'
ARG HERMES_INSTALL_BROWSER='true'
ARG USER_NAME='hermes'
ARG USER_UID='10000'
ARG USER_GID='10000'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

ENV UV_LINK_MODE=copy

USER "${USER_NAME}"
WORKDIR /opt/cli

# Install Hermes Agent and its pinned toolchain (with Chromium for the browser
# tool unless HERMES_INSTALL_BROWSER=false), bake the Webapp bundle, and drop
# build-only files (git history, tests, node_modules, package caches).
RUN \
      --mount=type=cache,target="/home/${USER_NAME}/.cache/uv",uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      hermes_version="${HERMES_VERSION#v}" \
      && browser_args=() \
      && if [[ "${HERMES_INSTALL_BROWSER}" != 'true' ]]; then browser_args+=(--skip-browser); fi \
      && curl -fsSL "https://raw.githubusercontent.com/NousResearch/hermes-agent/v${hermes_version}/scripts/install.sh" \
        | bash -s -- --branch "v${hermes_version}" \
          --dir /opt/cli/hermes --hermes-home "${HERMES_HOME}" \
          --non-interactive --no-gateway-service "${browser_args[@]}" \
      && /opt/cli/hermes/.hermes/bin/hermes webapp --build-only \
      && test -f /opt/cli/hermes/apps/desktop/dist-webapp/index.html \
      && test -f /opt/cli/hermes/ui-tui/dist/entry.js \
      && printf 'docker\n' > /opt/cli/hermes/.install_method \
      && rm -rf /opt/cli/hermes/.build /opt/cli/hermes/.git /opt/cli/hermes/tests \
        "${HERMES_HOME}/.env" "${HERMES_HOME}/cache/pnpm" "${HERMES_HOME}/cache/uv" \
      && find /opt/cli/hermes -type d \( -name node_modules -o -name __pycache__ \) -prune -exec rm -rf {} + \
      && mv "${HERMES_HOME}" /opt/cli/hermes-home \
      && printf '%s\n' "${hermes_version}" > /opt/cli/hermes-runtime-stamp


FROM base AS runtime

ARG HERMES_INSTALL_BROWSER='true'
ARG USER_NAME='hermes'
ARG USER_UID='10000'
ARG USER_GID='10000'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

# Run the TUI from its prebuilt bundle; the image carries no node_modules.
ENV HERMES_TUI_DIR=/opt/cli/hermes/ui-tui

COPY --from=builder --chown="${USER_UID}:${USER_GID}" /opt/cli /opt/cli

# The installer-built runtime (installs/ and tools/, about 1.6 GB) stays in
# the image under /opt/cli/hermes-home. HERMES_HOME only links to it (here,
# and again by entrypoint.sh on a mounted volume), so a fresh or network
# filesystem costs no copy at start. When Chromium is installed, check that
# it starts headless with the shared libraries above.
RUN \
      --mount=type=bind,source=entrypoint.sh,target=/tmp/entrypoint.sh \
      install -m 0755 /tmp/entrypoint.sh /opt/cli/entrypoint.sh \
      && install -d -m 0755 -o "${USER_UID}" -g "${USER_GID}" "${HERMES_HOME}" \
      && ln -s /opt/cli/hermes-home/installs "${HERMES_HOME}/installs" \
      && ln -s /opt/cli/hermes-home/tools "${HERMES_HOME}/tools" \
      && chown -h "${USER_UID}:${USER_GID}" "${HERMES_HOME}/installs" "${HERMES_HOME}/tools" \
      && ln -sf /opt/cli/hermes/.hermes/bin/hermes /usr/local/bin/hermes \
      && set -- /opt/cli/hermes-home/tools/ffmpeg-*/bin/ffmpeg \
      && test "$#" -eq 1 \
      && test -x "$1" \
      && ln -sf "$1" /usr/local/bin/ffmpeg \
      && if [ -e "${1%/ffmpeg}/ffprobe" ]; then \
        ln -sf "${1%/ffmpeg}/ffprobe" /usr/local/bin/ffprobe; \
      fi \
      && set -- /opt/cli/hermes-home/tools/ripgrep-*/rg \
      && test "$#" -eq 1 \
      && test -x "$1" \
      && ln -sf "$1" /usr/local/bin/rg \
      && if [[ "${HERMES_INSTALL_BROWSER}" == 'true' ]]; then \
        mapfile -t chrome_bins < <(find /opt/cli/hermes-home/tools -mindepth 2 -maxdepth 3 -type f -name chrome -perm -u+x) \
        && test "${#chrome_bins[@]}" -eq 1 \
        && chrome_dom="$(HOME=/tmp/chrome-check "${chrome_bins[0]}" --headless --no-sandbox --disable-gpu \
          --disable-dev-shm-usage --user-data-dir=/tmp/chrome-check --dump-dom about:blank)" \
        && [[ "${chrome_dom}" == *'<html'* ]] \
        && rm -rf /tmp/chrome-check; \
      fi

USER "${USER_NAME}"
WORKDIR "/home/${USER_NAME}"

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
  CMD ["hermes", "--version"]

ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/opt/cli/entrypoint.sh"]
CMD ["hermes", "gateway", "run"]
