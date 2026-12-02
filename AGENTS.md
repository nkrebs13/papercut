# AGENTS.md

Guidelines for agents modifying the `papercut` repository.

## Invariants

- **Bash 3.2 compatibility**: `bin/papercut` and `tests/*.sh` must work under macOS system `/bin/bash` (3.2) as well as modern GNU bash. Avoid bash 4+ features (`declare -A`, `mapfile`, `${var,,}`, etc.).
- **macOS and Linux portability**: Use portable BSD + GNU flags (`find -H`, `mktemp "${TMPDIR:-/tmp}/..."`, `date`, `sed`).
- **Python < 3.11 fallback**: `install.sh` uses `tomllib` only for Codex/Grok TOML edits; everything else (including `agy` JSON settings and `--uninstall` without Codex roots) must work without `tomllib`.
- **Single source of truth for agent doctrine**: Edit `AGENT-INSTRUCTIONS.md`, never installed copies (`~/.codex/AGENTS.md`, `~/.grok/AGENTS.md`, `~/.gemini/config/rules/papercuts.md`). Re-run `./install.sh` after changing `AGENT-INSTRUCTIONS.md`.
- **Test isolation**: All tests run against a temporary `HOME` and must unset all agent env markers (`CODEX_*`, `CLAUDE*`, `ANTIGRAVITY_*`, `PAPERCUT_*`) so running tests inside a coding agent never leaks session state.

## Required Checks

```bash
shellcheck bin/papercut install.sh get.sh tests/*.sh
for t in tests/test-*.sh; do bash "$t" || exit 1; done
for t in tests/test-*.sh; do /bin/bash "$t" || exit 1; done   # macOS bash 3.2
```

Also verify the Python < 3.11 path (simulated missing `tomllib`):

```bash
tmp=$(mktemp -d)
echo 'raise ImportError("simulated python < 3.11")' > "$tmp/tomllib.py"
PYTHONPATH="$tmp" bash tests/test-install.sh
rm -rf "$tmp"
```
