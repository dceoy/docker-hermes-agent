#!/usr/bin/env bash
set -euo pipefail

(
  flock -x 9

  # Seed the installer-built Hermes runtime (installs/ and tools/) from the
  # image seed. The build-time stamp identifies the runtime; the completion
  # marker in the volume is published only after a successful seed, so an
  # image upgrade or an interrupted seed reseeds on the next start. User
  # state (config, auth, sessions, ...) is never overwritten, and existing
  # directory permissions are left alone. The image seeds no .env file:
  # configuration comes from environment variables set by the platform.
  hermes_seed_stamp='/opt/cli/hermes-runtime-stamp'
  hermes_home="${HERMES_HOME:-${HOME}/.hermes}"
  hermes_marker="${hermes_home}/.docker-hermes-agent-runtime-stamp"
  if [[ -d /opt/cli/hermes-home && -r "${hermes_seed_stamp}" ]]; then
    seed_stamp="$(< "${hermes_seed_stamp}")"
    recorded_stamp=''
    if [[ -r "${hermes_marker}" ]]; then
      recorded_stamp="$(< "${hermes_marker}")"
    fi
    if [[ -n "${seed_stamp}" && "${recorded_stamp}" != "${seed_stamp}" ]]; then
      mkdir -p "${hermes_home}"
      rm -f "${hermes_marker}"
      # Stash PM opt-out files (declined-extras.json, declined-packages.json)
      # before replacing installs/ and tools/. Atomic build-then-rename ensures
      # an interrupted reseed reuses the complete stash on retry instead of
      # recapturing from a partially replaced runtime.
      declined_stash="${hermes_home}/.docker-hermes-agent-declined"
      if [[ ! -d "${declined_stash}" ]]; then
        rm -rf "${hermes_home}"/.docker-hermes-agent-declined.tmp.* \
          "${hermes_home}"/.docker-hermes-agent-declined.retired.*
        declined_stash_tmp="$(mktemp -d "${hermes_home}/.docker-hermes-agent-declined.tmp.XXXXXX")"
        for runtime_dir in installs tools; do
          runtime_src="${hermes_home}/${runtime_dir}"
          if [[ -d "${runtime_src}" ]]; then
            while IFS= read -r -d '' declined_file; do
              declined_rel="${declined_file#"${runtime_src}/"}"
              mkdir -p "${declined_stash_tmp}/${runtime_dir}/$(dirname "${declined_rel}")"
              cp -a "${declined_file}" "${declined_stash_tmp}/${runtime_dir}/${declined_rel}"
            done < <(find "${runtime_src}" \
              \( -name declined-extras.json -o -name declined-packages.json \) -print0)
          fi
        done
        mv "${declined_stash_tmp}" "${declined_stash}"
      fi
      for runtime_dir in installs tools; do
        if [[ -d "/opt/cli/hermes-home/${runtime_dir}" ]]; then
          rm -rf "${hermes_home:?}/${runtime_dir}"
          rsync -a "/opt/cli/hermes-home/${runtime_dir}/" "${hermes_home}/${runtime_dir}/"
        fi
        if [[ -d "${declined_stash}/${runtime_dir}" ]]; then
          rsync -aI "${declined_stash}/${runtime_dir}/" "${hermes_home}/${runtime_dir}/"
        fi
      done
      # Retire the restored stash by renaming it to a unique sibling
      # before deleting its contents: an interruption during the recursive
      # deletion then leaves only the sibling (swept with the capture
      # orphans above), never a partial directory at the stash path that a
      # retry could mistake for a complete stash.
      if [[ -d "${declined_stash}" ]]; then
        declined_retired="$(mktemp -d "${hermes_home}/.docker-hermes-agent-declined.retired.XXXXXX")"
        mv "${declined_stash}" "${declined_retired}/stash"
        rm -rf "${declined_retired}"
      fi
      rsync -rt --ignore-existing --exclude='/installs/' --exclude='/tools/' \
        /opt/cli/hermes-home/ "${hermes_home}/"
      marker_tmp="$(mktemp "${hermes_home}/.docker-hermes-agent-runtime-stamp.XXXXXX")"
      printf '%s\n' "${seed_stamp}" > "${marker_tmp}"
      mv -f "${marker_tmp}" "${hermes_marker}"
    fi
  fi
) 9> "${HOME}/.docker-hermes-agent-init.lock"

exec "${@}"
