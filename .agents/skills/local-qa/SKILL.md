---
name: local-qa
description: Run local QA including formatting and linting for the repository. Use whenever any file has been updated, and install missing QA tools before rerunning.
disable-model-invocation: false
---

# Local QA (format and lint)

Run the local QA script `scripts/qa.sh` in this skill.

## Procedure

- Execute `mise exec -- bash .agents/skills/local-qa/scripts/qa.sh` from the repository root when this skill is triggered.
- Capture and summarize key output (success/failure, major warnings, and any files modified).
- If the script fails due to missing tooling, install the missing tool(s) and rerun the script once.
- Install `mise` using the platform's supported installation method if it is missing, then run `mise install --locked` to install the locked `pnpm` and `uv` tools from `mise.toml`.
- The script runs npm packages with `pnpm dlx`, PyPI packages with `uvx`, and aqua packages with `mise x` (each with a 1-day release-age cooldown and `MISE_LOCKFILE=false` so `mise.lock` is never modified).
- If installation fails or a package manager is unavailable, report exactly what failed and why.
