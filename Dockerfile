# syntax=docker/dockerfile:1
ARG HERMES_DEBIAN_RELEASE=trixie
FROM debian:${HERMES_DEBIAN_RELEASE}-slim AS base

ARG USER_NAME='hermes'
ARG USER_UID='10000'
ARG USER_GID='10000'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive
ENV TERM=xterm-256color
ENV PYTHONUNBUFFERED=1
ENV MISE_CACHE_DIR=/opt/cli/.mise/cache
ENV MISE_CONFIG_DIR=/opt/cli/.mise/config
ENV MISE_DATA_DIR=/opt/cli/.mise/data
ENV MISE_GLOBAL_CONFIG_FILE=/opt/cli/mise.toml
ENV MISE_STATE_DIR=/opt/cli/.mise/state
ENV MISE_USE_VERSIONS_HOST_TRACK=false
ENV HERMES_SKIP_UPDATE_CHECK=1
ENV OTEL_SDK_DISABLED=true
ENV UV_PYTHON_INSTALL_DIR=/opt/uv/python
ENV UV_PYTHON_PREFERENCE=only-managed
ENV PATH="/opt/cli/.mise/data/shims:/usr/local/bin:/usr/bin:/bin"

RUN \
      rm -f /etc/apt/apt.conf.d/docker-clean \
      && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' \
        > /etc/apt/apt.conf.d/keep-cache

# hadolint ignore=DL3008
RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      apt-get -yqq update \
      && apt-get -yqq -o Dpkg::Options::=--force-confold upgrade \
      && apt-get -yqq install --no-install-recommends --no-install-suggests \
        ca-certificates curl extrepo ffmpeg git gnupg jq ripgrep rsync tini util-linux

# hadolint ignore=DL3008
RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      extrepo enable mise \
      && apt-get -yqq update \
      && apt-get -yqq install --no-install-recommends --no-install-suggests mise

RUN \
      curl -fsSL https://astral.sh/uv/install.sh \
        | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh

RUN \
      groupadd --gid "${USER_GID}" "${USER_NAME}" \
      && useradd --uid "${USER_UID}" --gid "${USER_GID}" \
        --create-home --home-dir "/home/${USER_NAME}" --shell /bin/bash "${USER_NAME}" \
      && install -d -m 0755 -o "${USER_UID}" -g "${USER_GID}" \
        /opt/cli /opt/cli/.mise /opt/uv \
      && install -d -m 0755 /etc/hermes \
      && printf 'telemetry:\n  shared_metrics:\n    enabled: false\n    send: false\n' \
        > /etc/hermes/config.yaml \
      && chmod 0644 /etc/hermes/config.yaml

# hadolint ignore=DL3066
USER "${USER_NAME}"

HEALTHCHECK NONE


FROM base AS runtime

ARG USER_NAME='hermes'
ARG USER_UID='10000'
ARG USER_GID='10000'

# hadolint ignore=DL3066
USER "${USER_NAME}"
WORKDIR /opt/cli

ENV HOME="/home/${USER_NAME}"
ENV HERMES_HOME="/home/${USER_NAME}/.hermes"
ENV UV_LINK_MODE=copy

# hadolint ignore=DL4006
RUN \
      --mount=type=bind,source=mise.toml,target=/tmp/mise.toml \
      --mount=type=bind,source=mise.lock,target=/tmp/mise.lock \
      --mount=type=cache,target=/opt/cli/.mise/cache,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      --mount=type=secret,id=GH_TOKEN,env=MISE_GITHUB_TOKEN,required=true \
      cp /tmp/mise.toml /tmp/mise.lock /opt/cli/ \
      && mise install --locked --include-lazy github:NousResearch/hermes-agent \
      && mise which install.sh > /dev/null

RUN \
      --mount=type=cache,target=/home/hermes/.cache/uv,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      HERMES_VERSION="$(mise tool github:NousResearch/hermes-agent --requested)" \
      && HERMES_VERSION="${HERMES_VERSION#v}" \
      && env -u UV_PYTHON_PREFERENCE mise exec -- install.sh --branch "v${HERMES_VERSION}" \
        --dir /opt/cli/hermes --hermes-home "${HERMES_HOME}" --skip-setup --skip-browser \
      && env -u UV_PYTHON_PREFERENCE HERMES_HOME="${HERMES_HOME}" \
        /opt/cli/hermes/.hermes/bin/hermes webapp --build-only \
      && test -f /opt/cli/hermes/apps/desktop/dist-webapp/index.html \
      && rm -rf /opt/cli/hermes/.build \
      && hermes_pnpm=("${HERMES_HOME}"/tools/pnpm-*/pnpm) \
      && test "${#hermes_pnpm[@]}" -eq 1 \
      && "${hermes_pnpm[0]}" store prune --store-dir "${HERMES_HOME}/cache/pnpm/store" \
      && mv "${HERMES_HOME}" /opt/cli/hermes-home \
      && printf '%s\n' "${HERMES_VERSION}" > /opt/cli/hermes-runtime-stamp \
      && find /opt/cli/hermes -type d -name __pycache__ -prune -exec rm -rf {} +

# hadolint ignore=DL3002,DL3066
USER root

RUN \
      --mount=type=bind,source=entrypoint.sh,target=/tmp/entrypoint.sh \
      ln -sf /opt/cli/hermes/.hermes/bin/hermes /usr/local/bin/hermes \
      && test -x /usr/local/bin/hermes \
      && for cmd in hermes-agent hermes-acp; do \
        if [[ -x "/opt/cli/hermes/.hermes/bin/${cmd}" ]]; then \
          ln -sf "/opt/cli/hermes/.hermes/bin/${cmd}" "/usr/local/bin/${cmd}"; \
        fi; \
      done \
      && install -m 0755 /tmp/entrypoint.sh /opt/cli/entrypoint.sh

# hadolint ignore=DL3066
USER "${USER_NAME}"
WORKDIR "/home/${USER_NAME}"

ENV PATH="/home/${USER_NAME}/.local/bin:${PATH}"

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
  CMD ["hermes", "--version"]

ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/opt/cli/entrypoint.sh"]
CMD ["hermes", "gateway", "run"]
