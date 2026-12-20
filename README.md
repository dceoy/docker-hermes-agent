# docker-hermes-agent

Container configuration for [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent).

[![CI](https://github.com/dceoy/docker-hermes-agent/actions/workflows/ci.yml/badge.svg)](https://github.com/dceoy/docker-hermes-agent/actions/workflows/ci.yml)

## Docker image

The image builds on the Docker Hardened Image `dhi.io/debian-base:trixie-dev`
(Debian 13), installs Hermes Agent with its upstream installer at the version
pinned in `mise.toml` / `mise.lock`, bakes the Webapp bundle at build time, and
disables shared telemetry (`/etc/hermes/config.yaml`).

Pull the published image from
[Docker Hub](https://hub.docker.com/r/dceoy/hermes-agent):

```sh
docker image pull dceoy/hermes-agent:latest
```

The published image is `linux/arm64` only. The Dockerfile also builds for
`linux/amd64`, and CI checks that build on pull requests. On an `amd64` host,
build locally instead of pulling. The build needs a Docker Hub login for DHI and
`GH_TOKEN` for the build secret so `mise` does not hit unauthenticated GitHub
API rate limits:

```sh
docker login dhi.io
GH_TOKEN="$(gh auth token)" docker compose build
```

In GitHub Actions, the repository secret `DOCKER_TOKEN` (a Docker Hub access
token) authenticates to both `dhi.io` and `docker.io` and publishes built
`linux/arm64` images to Docker Hub on pushes to `main` and manual `build`
workflow dispatches.

## Usage

### Messaging gateway

Configure a messaging platform, then start the gateway:

```sh
docker compose run --rm hermes-gateway hermes gateway setup
docker compose up -d hermes-gateway
```

### Interactive CLI

Start an interactive chat session against the shared `home-data` volume:

```sh
docker compose --profile cli run --rm hermes-cli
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

Add credentials to your local `.env` (gitignored; protect it with
`chmod 600 .env` and never commit it). Generate the password with
`openssl rand -hex 24` and the session-signing secret with
`openssl rand -hex 32`:

```dotenv
HERMES_UI_USER=admin
HERMES_UI_PASSWORD=<generated-password>
HERMES_UI_SECRET=<generated-session-secret>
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

## Runtime isolation

`hermes-gateway` and `hermes-cli` run as the unprivileged `hermes` user
(UID/GID `10000`), drop all Linux capabilities (`cap_drop: [ALL]`), and set
`no-new-privileges:true`.

`HERMES_PIDS_LIMIT` sets each service's PIDs cgroup limit. It defaults to `-1`
(unlimited); set a limit (for example `HERMES_PIDS_LIMIT=1024`) after measuring
task counts under representative workloads.

## Image layout

- **Home:** at runtime, `HOME` is `/home/hermes` on the `home-data` volume and
  `HERMES_HOME` is `/home/hermes/.hermes`. When the image's Hermes version
  changes, `entrypoint.sh` replaces `~/.hermes/installs` and `~/.hermes/tools`
  from `/opt/cli/hermes-home` (preserving `declined-extras.json` and
  `declined-packages.json`) and adds missing files without overwriting user
  config or state. It serializes initialization with `flock`. Do not run
  `docker compose down -v` if you want to keep your configuration.
- **Tools:** `mise` installs the pinned `NousResearch/hermes-agent` installer
  under `/opt/cli/.mise`; `uv` lives in `/usr/local/bin` with uv-managed Python
  under `/opt/uv/python`. The Hermes launcher is linked at
  `/usr/local/bin/hermes`.
- **Build inputs:** the Dockerfile stages files with BuildKit
  `RUN --mount=type=bind`, not `COPY` or `ADD`.

## Dependencies

Install `mise`, `pnpm`, and `uv`, then install the locked local QA tools and
dependencies:

```sh
mise install --locked
pnpm install --frozen-lockfile
uv sync --locked
```

To refresh dependencies within declared constraints:

```sh
pnpm update --lockfile-only --ignore-scripts --no-save
uv lock --upgrade
```

Update a standalone tool or the Hermes Agent release with
`mise lock --bump <tool>` and commit `mise.lock` with `mise.toml`. Dependabot
checks GitHub Actions, Docker, uv, npm, and Docker Compose dependencies daily,
and Renovate handles `mise` and lockfile maintenance.
