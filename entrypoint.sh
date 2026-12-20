#!/usr/bin/env bash
set -euo pipefail

hermes_seed='/opt/cli/hermes-home'
hermes_seed_stamp='/opt/cli/hermes-runtime-stamp'
hermes_home="${HERMES_HOME:-${HOME}/.hermes}"

# A mounted volume (for example an NFS share on Cloud Run) must be writable by
# the image user; the image does not start as root to take ownership of it.
if ! mkdir -p "${hermes_home}" 2> /dev/null || [[ ! -w "${hermes_home}" ]]; then
  echo "entrypoint.sh: ${hermes_home} is not writable by UID $(id -u);" \
    "give the volume to $(id -u):$(id -g)" >&2
  exit 1
fi

(
  flock -x 9

  if [[ -d "${hermes_seed}" ]]; then
    # The installer-built runtime (installs/ and tools/) stays in the image.
    # HERMES_HOME links to it, so a fresh or network volume costs no copy at
    # start and an image upgrade switches the runtime with the links. A copy
    # seeded by an earlier image is replaced with the link.
    for runtime_dir in installs tools; do
      runtime_link="${hermes_home}/${runtime_dir}"
      runtime_target="${hermes_seed}/${runtime_dir}"
      if [[ ! -L "${runtime_link}" || "$(readlink "${runtime_link}")" != "${runtime_target}" ]]; then
        rm -rf "${runtime_link}"
        ln -s "${runtime_target}" "${runtime_link}"
      fi
    done
    rm -rf "${hermes_home}"/.docker-hermes-agent-declined*

    # Seed the default config and other files once per image version. User
    # state (config, auth, sessions, ...) is never overwritten. The seed holds
    # no .env file: configuration comes from environment variables.
    if [[ -r "${hermes_seed_stamp}" ]]; then
      hermes_marker="${hermes_home}/.docker-hermes-agent-runtime-stamp"
      seed_stamp="$(< "${hermes_seed_stamp}")"
      recorded_stamp=''
      if [[ -r "${hermes_marker}" ]]; then
        recorded_stamp="$(< "${hermes_marker}")"
      fi
      if [[ -n "${seed_stamp}" && "${recorded_stamp}" != "${seed_stamp}" ]]; then
        rsync -rt --ignore-existing --exclude='/installs/' --exclude='/tools/' \
          "${hermes_seed}/" "${hermes_home}/"
        marker_tmp="$(mktemp "${hermes_marker}.XXXXXX")"
        printf '%s\n' "${seed_stamp}" > "${marker_tmp}"
        mv -f "${marker_tmp}" "${hermes_marker}"
      fi
    fi
  fi
) 9> "${hermes_home}/.docker-hermes-agent-init.lock"

exec "${@}"
