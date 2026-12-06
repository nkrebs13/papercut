# Changelog

## Unreleased

- `--group`, `--tool` filters and `--resolve --tool` now compare tools by a key
  (trimmed, lowercased, basename for path-like tools), so `scripts/device-lease.py`
  and `device-lease.py` are one group and one selector. A group shows its most
  common spelling; the log and ledger keep the tool as written.

## 0.3.0 - 2026-12-02

- Antigravity (`agy`) support:
  - `papercut` detects Antigravity sessions via `ANTIGRAVITY_AGENT` /
    `ANTIGRAVITY_CONVERSATION_ID` (`agent: "agy"`, precedence `codex > claude > agy`),
    and `--stats` counts Antigravity conversations across CLI, App, and IDE data
    directories.
  - `install.sh` auto-detects Antigravity (`~/.gemini/config` or
    `~/.gemini/antigravity*`), installs a managed `always_on` global rule at
    `~/.gemini/config/rules/papercuts.md`, symlinks
    `~/.gemini/config/skills/papercuts`, and adds `write_file(<log dir>)` and
    `command(papercut)` to `~/.gemini/antigravity-cli/settings.json` when the
    CLI directory exists (tracking added entries so `--uninstall` preserves any
    pre-existing rules).
- `papercut --stats` now uses `find -H` when counting session files so symlinked
  session directories (such as `~/.claude/projects` pointing to another disk)
  report real per-session rates instead of `n/a`.
- Damaged JSONL lines that parse as non-object JSON values (numbers, strings,
  arrays) are now skipped cleanly instead of failing downstream `jq` reads.
- Field-only triage decisions (no `--tool` and no `--match`, such as
  `--fixable fixed`) now cover only entries logged before the decision and never
  flag later entries as regressions.
- `install.sh --uninstall` exits 0 on python3 < 3.11 when Codex's `config.toml`
  has no papercut entry to remove, so `--uninstall && rm -rf ~/.local/share/papercut`
  finishes. It still exits 3 when the entry is there and can't be edited.

## 0.2.0 - 2026-10-28

- One-line install: `curl -fsSL https://raw.githubusercontent.com/nkrebs13/papercut/main/get.sh | bash`
  downloads the latest release into `~/.local/share/papercut` and runs the
  installer; run it again to update.
- `papercut --group` prints the open papercuts grouped by tool, along with
  fixes that didn't hold, recurring wontfix decisions and resolved counts, as
  one JSON object (`papercut --help` lists what's in it). `papercut --stats`
  prints counts, a 14-day trend and how often each agent logs per session.
- Read filters for `--tail`, `--group`, `--stats` and `--annotate`: `--since`,
  `--agent`, `--category`, `--tool`, `--fixable` and `--project`.
- The papercuts skill now reads `papercut --group` and `papercut --stats`
  instead of running its own jq, so it is shorter and its data path is tested.
- `--annotate` and `--triage` are about three times faster on large logs
  (on a 4,800-entry log with 230 decisions, `--annotate` went from about 4.0 s
  to 1.3 s): decisions and entries are matched by tool instead of every pair.

## 0.1.0 - 2026-10-28

First public release.

- `papercut`, a bash + jq CLI that appends one-line friction reports to a
  shared JSONL log. It detects Claude Code and Codex sessions automatically;
  Grok, or anything else, passes `--agent` or sets `PAPERCUT_AGENT`.
- Read modes: `--tail`, `--count`, `--annotate` and `--where`. A damaged log
  line is skipped rather than hiding the rest, and control characters are
  stripped before anything is printed.
- A triage ledger. `--resolve` records fixed, wontfix or ticketed decisions in
  a separate file instead of rewriting the log, and `--triage` lists them,
  flagging fixes that didn't hold.
- The `papercuts` skill for Claude Code, Codex and Grok: it groups the log by
  root cause and ranks it into a fix list.
- `install.sh` sets it up for any mix of Claude Code, Codex and Grok
  (`--agents`), with `--check` and `--uninstall`. Uninstall removes what
  install added and deletes the files it created.
