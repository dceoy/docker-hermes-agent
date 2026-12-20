---
name: local-qa
description: Run local QA including formatting and linting for the repository. Use whenever any file has been updated, and install missing QA tools before rerunning.
disable-model-invocation: false
---

# Local QA (format and lint)

Run the local QA script `scripts/qa.sh` in this skill.

## Procedure

- Execute `bash .agents/skills/local-qa/scripts/qa.sh` from the repository root when this skill is triggered.
- Capture and summarize key output (success/failure, major warnings, and any files modified).
- If the script fails due to missing tooling, install the missing tool(s) and rerun the script once.
- The script runs npm packages with `pnpx`, PyPI packages with `uvx`, and aqua packages with `mise x` (each with a 1-day release-age cooldown and without mutating `mise.lock`).
- Install `pnpm`, `uv`, and `mise` with their official standalone installers if any are missing.
- If installation fails or a package manager is unavailable, report exactly what failed and why.
