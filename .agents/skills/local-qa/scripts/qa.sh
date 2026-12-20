#!/usr/bin/env bash

set -euox pipefail
cd "$(git rev-parse --show-toplevel)"

COOLDOWN_DAYS=1
export UV_EXCLUDE_NEWER="${COOLDOWN_DAYS} days"
export NPM_CONFIG_MIN_RELEASE_AGE="${COOLDOWN_DAYS}"
export PNPM_CONFIG_MINIMUM_RELEASE_AGE=$((COOLDOWN_DAYS * 24 * 60))
export MISE_MINIMUM_RELEASE_AGE="${COOLDOWN_DAYS}d"
export MISE_LOCKFILE=false

# Markdown and JSON (npm via pnpm dlx)
pnpm dlx oxfmt --write './**/*.{md,json}'
if [[ -f .markdownlint-cli2.jsonc ]]; then
  git ls-files -z -- '*.md' '*.mdx' | xargs -0 -t pnpm dlx markdownlint-cli2 --fix --config .markdownlint-cli2.jsonc
else
  (
    trap 'rm -f .markdownlint-cli2.jsonc' EXIT
    printf '%s\n' '{"config":{"MD013":false,"MD033":false,"MD041":false}}' > .markdownlint-cli2.jsonc
    git ls-files -z -- '*.md' '*.mdx' | xargs -0 -t pnpm dlx markdownlint-cli2 --fix --config .markdownlint-cli2.jsonc
  )
fi

# YAML (PyPI via uvx)
git ls-files -z -- '*.yml' \
  | xargs -0 -t uvx yamllint -d '{"extends": "relaxed", "rules": {"line-length": "disable"}}'

# Dockerfile (aqua via mise x)
mise x aqua:hadolint/hadolint@latest -- hadolint Dockerfile

# Shell scripts (aqua via mise x)
git ls-files -z -- '*.sh' '*.bash' '*.bats' \
  | xargs -0 -t mise x aqua:mvdan/sh@latest -- shfmt --write --indent=2 --binary-next-line --case-indent --space-redirects
git ls-files -z -- '*.sh' '*.bash' '*.bats' \
  | xargs -0 -t mise x aqua:koalaman/shellcheck@latest -- shellcheck

# GitHub Actions (PyPI via uvx, aqua via mise x)
uvx zizmor --fix=safe .github/workflows
git ls-files -z -- '.github/workflows/*.yml' | xargs -0 -t mise x aqua:rhysd/actionlint@latest -- actionlint
uvx checkov --framework=all --output=github_failed_only --directory=.
