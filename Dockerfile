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

# ffmpeg and ripgrep come from the installer's pinned toolchain, not apt.
# hadolint ignore=DL3008
RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      apt-get -o Acquire::Retries=3 -yqq update \
      && apt-get -o Acquire::Retries=3 -yqq -o Dpkg::Options::=--force-confold upgrade \
      && apt-get -o Acquire::Retries=3 -yqq install --no-install-recommends --no-install-suggests \
        ca-certificates curl git jq libatomic1 openssh-client passwd procps rsync tini tmux util-linux xz-utils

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
ARG USER_NAME='hermes'
ARG USER_UID='10000'
ARG USER_GID='10000'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

ENV UV_LINK_MODE=copy

USER "${USER_NAME}"
WORKDIR /opt/cli

# Install Hermes Agent and its pinned toolchain, bake the Webapp bundle, and
# drop build-only files (git history, tests, node_modules, package caches).
RUN \
      --mount=type=cache,target="/home/${USER_NAME}/.cache/uv",uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      hermes_version="${HERMES_VERSION#v}" \
      && curl -fsSL "https://raw.githubusercontent.com/NousResearch/hermes-agent/v${hermes_version}/scripts/install.sh" \
        | bash -s -- --branch "v${hermes_version}" \
          --dir /opt/cli/hermes --hermes-home "${HERMES_HOME}" \
          --non-interactive --no-gateway-service --skip-browser \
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

ARG USER_NAME='hermes'
ARG USER_UID='10000'
ARG USER_GID='10000'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

# Run the TUI from its prebuilt bundle; the image carries no node_modules.
ENV HERMES_TUI_DIR=/opt/cli/hermes/ui-tui

COPY --from=builder --chown="${USER_UID}:${USER_GID}" /opt/cli /opt/cli

RUN \
      --mount=type=bind,source=entrypoint.sh,target=/tmp/entrypoint.sh \
      install -m 0755 /tmp/entrypoint.sh /opt/cli/entrypoint.sh \
      && ln -sf /opt/cli/hermes/.hermes/bin/hermes /usr/local/bin/hermes \
      && set -- /opt/cli/hermes-home/tools/ffmpeg-*/bin/ffmpeg \
      && test "$#" -eq 1 \
      && test -x "$1" \
      && ffmpeg_bin="${HERMES_HOME}${1#/opt/cli/hermes-home}" \
      && ln -sf "${ffmpeg_bin}" /usr/local/bin/ffmpeg \
      && if [ -e "${1%/ffmpeg}/ffprobe" ]; then \
        ln -sf "${ffmpeg_bin%/ffmpeg}/ffprobe" /usr/local/bin/ffprobe; \
      fi \
      && set -- /opt/cli/hermes-home/tools/ripgrep-*/rg \
      && test "$#" -eq 1 \
      && test -x "$1" \
      && ln -sf "${HERMES_HOME}${1#/opt/cli/hermes-home}" /usr/local/bin/rg

USER "${USER_NAME}"
WORKDIR "/home/${USER_NAME}"

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
  CMD ["hermes", "--version"]

ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/opt/cli/entrypoint.sh"]
CMD ["hermes", "gateway", "run"]
