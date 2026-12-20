# docker-hermes-agent

Container configuration for [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent).

[![CI](https://github.com/dceoy/docker-hermes-agent/actions/workflows/ci.yml/badge.svg)](https://github.com/dceoy/docker-hermes-agent/actions/workflows/ci.yml)

## Docker image

The image builds on the Docker Hardened Image `dhi.io/debian-base:trixie-dev`
(Debian 13), installs Hermes Agent (`HERMES_VERSION`) and its pinned toolchain
(including Chromium for the browser tool) via the official installer, bakes the
Webapp bundle at build time, marks
`/opt/cli/hermes/.install_method` as `docker`, and disables shared telemetry
(`/etc/hermes/config.yaml`). A multi-stage build keeps the runtime image to what
Hermes needs at run time: the `builder` stage runs the installer and drops git
history, tests, `node_modules`, and package caches before the `runtime` stage
copies `/opt/cli`.

Pull the published multi-architecture (`linux/amd64`, `linux/arm64`) image from
[Docker Hub](https://hub.docker.com/r/dceoy/hermes-agent):

```sh
docker image pull dceoy/hermes-agent:latest
```

Each build on `main` is tagged `latest`, `main`, `sha-<commit>`, and the Hermes
Agent version it contains (for example `1.0.8`). Pin a deployment to a version
tag with its digest (`dceoy/hermes-agent:1.0.8@sha256:...`) so that Renovate or
Dependabot can propose updates.

Set the build argument `HERMES_INSTALL_BROWSER=false` to leave Chromium out of
a local build (the browser tool is then unavailable).

To build locally, log in to DHI first:

```sh
docker login dhi.io
docker compose build
```

In GitHub Actions, the repository secret `DOCKER_TOKEN` (a Docker Hub access
token) authenticates to both `dhi.io` and `docker.io` and publishes built
`linux/amd64` and `linux/arm64` images to Docker Hub on pushes to `main` and
manual `build` workflow dispatches. Each platform builds on a native runner
(the installer's pinned `uv` crashes under QEMU emulation), and a final job
publishes the multi-platform tags.

## Usage

### Configuration

The image targets Cloud Run-style deployments and reads its configuration from
environment variables only; it neither ships nor requires a `.env` file. On a
cloud platform, set them as service environment variables (secrets from a
secret manager). With Compose, export them in the shell before
`docker compose up`; `compose.yml` passes these through when set:

- **Model and voice providers:** `OPENAI_API_KEY`, `GEMINI_API_KEY`,
  `OPENROUTER_API_KEY`, `ELEVENLABS_API_KEY`, `HUGGINGFACE_API_KEY`
- **Messaging gateways:** `TELEGRAM_BOT_TOKEN`, `DISCORD_BOT_TOKEN`,
  `SLACK_BOT_TOKEN`, `SLACK_APP_TOKEN`
- **Microsoft Teams:** `TEAMS_CLIENT_ID`, `TEAMS_CLIENT_SECRET`,
  `TEAMS_TENANT_ID`, `TEAMS_ALLOWED_USERS`, `TEAMS_PORT` (default `3978`)
- **Google Chat:** `GOOGLE_CHAT_PROJECT_ID`, `GOOGLE_CHAT_SUBSCRIPTION_NAME`,
  `GOOGLE_CHAT_SERVICE_ACCOUNT_JSON`, `GOOGLE_CHAT_ALLOWED_USERS`
- **API server:** `API_SERVER_HOST`, `API_SERVER_KEY`
- **Webapp Basic Auth:** `HERMES_UI_USER`, `HERMES_UI_PASSWORD`,
  `HERMES_UI_SECRET` (mapped to `HERMES_DASHBOARD_BASIC_AUTH_*`)
- **Compose only:** `HERMES_IMAGE`, `DEBIAN_TAG`, `HERMES_VERSION`,
  `HERMES_INSTALL_BROWSER`,
  `HERMES_USER_NAME`, `HERMES_USER_UID`, `HERMES_USER_GID`,
  `HERMES_PIDS_LIMIT`, `HERMES_API_PORT`, `HERMES_WEBAPP_PORT`,
  `HERMES_TEAMS_PORT`

### Messaging gateway

Configure a messaging platform, then start the gateway:

```sh
docker compose run --rm hermes-gateway hermes gateway setup
docker compose up -d hermes-gateway
```

### Interactive CLI

Start an interactive chat session against the shared `home-data` volume:

```sh
docker compose run --rm hermes-gateway hermes chat
```

For a terminal UI inside a running gateway container:

```sh
docker compose exec -it hermes-gateway hermes --tui
```

### Browser UI (Webapp)

The gateway also serves the Desktop-style Webapp built into the image
(`/opt/cli/hermes/apps/desktop/dist-webapp`). Compose binds port `9120` to the
host's loopback interface (`http://127.0.0.1:9120`). Because the Webapp listens
on `0.0.0.0` inside Docker, Hermes serves it only when Basic Auth credentials
are configured.

Set the credentials as environment variables. Generate the password with
`openssl rand -hex 24` and the session-signing secret with
`openssl rand -hex 32`:

```sh
export HERMES_UI_USER=admin
export HERMES_UI_PASSWORD="$(openssl rand -hex 24)"
export HERMES_UI_SECRET="$(openssl rand -hex 32)"
```

Enable the Webapp in `~/.hermes` and restart the gateway:

```sh
docker compose run --rm hermes-gateway hermes config set webapp.enabled true
docker compose run --rm hermes-gateway hermes config set webapp.host 0.0.0.0
docker compose run --rm hermes-gateway hermes config set webapp.port 9120
docker compose run --rm hermes-gateway hermes config set webapp.public_url http://localhost:9120
docker compose up -d --force-recreate hermes-gateway
docker compose exec hermes-gateway hermes webapp --status
```

Open `http://localhost:9120` on the Docker host and sign in. For a remote Docker
host, keep the port private and forward it over SSH:

```sh
ssh -L 9120:127.0.0.1:9120 user@remote-host
```

The management Dashboard (port `9119`) is not enabled: the image uses `tini`,
not the upstream image's s6 supervisor.

### Cloud Run and other platforms

The container runs as UID/GID `10000` from the start and never as root, so a
volume mounted at `/home/hermes` (for example an NFS share) must be owned by
`10000:10000`; `entrypoint.sh` exits with an error when `HERMES_HOME` is not
writable. Cloud Run ignores the image `HEALTHCHECK`; configure a startup probe
on the served port instead (for example `/api/status` for the Webapp or
`/health` for the API server).

## Runtime isolation

`hermes-gateway` runs as the unprivileged `hermes` user (UID/GID `10000`), drops
all Linux capabilities (`cap_drop: [ALL]`), and sets `no-new-privileges:true`.

`HERMES_PIDS_LIMIT` sets the service's PIDs cgroup limit. It defaults to `-1`
(unlimited); set a limit (for example `HERMES_PIDS_LIMIT=1024`) after measuring
task counts under representative workloads.

## Image layout

- **Home:** at runtime, `HOME` is `/home/hermes` on the `home-data` volume and
  `HERMES_HOME` is `/home/hermes/.hermes`. The installer-built runtime
  (`installs/` and `tools/`, about 1.6 GB) stays in the image under
  `/opt/cli/hermes-home`; `entrypoint.sh` links `~/.hermes/installs` and
  `~/.hermes/tools` to it (replacing a copy left by an earlier image), so the
  volume holds only user state and nothing is copied at start. When the
  image's Hermes version changes, it adds missing default files without
  overwriting user config or state. The seed contains no `.env` file. It
  serializes initialization with `flock`. Package opt-outs and packages
  installed at run time live in the container's own filesystem and reset when
  the container is recreated. Do not run `docker compose down -v` if you want
  to keep your configuration.
- **Tools:** Hermes Agent is installed under `/opt/cli/hermes` with
  `/opt/cli/hermes/.hermes/bin` on `PATH` and `/usr/local/bin/hermes`
  symlinked. Its pinned `uv`, Python, Node, `pnpm`, `ffmpeg`, and `ripgrep`
  and Chromium are managed by Hermes's installer under `$HERMES_HOME/tools`;
  `ffmpeg`, `ffprobe`, and `rg` are symlinked into `/usr/local/bin`. The TUI runs from
  its prebuilt bundle (`HERMES_TUI_DIR=/opt/cli/hermes/ui-tui`).
- **Build inputs:** the Dockerfile stages build-context files with BuildKit
  `RUN --mount=type=bind`, not `COPY` or `ADD`; only the `builder` stage's
  `/opt/cli` is copied into `runtime`.

## Maintenance

Bump `HERMES_VERSION` in `Dockerfile` and `compose.yml` to upgrade Hermes
Agent; the next build on `main` publishes the matching version tag. Dependabot checks GitHub Actions, Docker, and Docker
Compose dependencies daily. Local QA
(`bash .agents/skills/local-qa/scripts/qa.sh`) runs linters ephemerally with
`pnpm dlx`, `uvx`, and `mise x`.
