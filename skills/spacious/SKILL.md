---
name: spacious
description: Inspect macOS disk space, system health, clean history, installers, Universal app binaries, and allowlisted maintenance tasks safely using the Spacious CLI (--dry-run by default).
---

# Spacious Agent Skill

Use Spacious (`Spacious.app/Contents/MacOS/ToolulaCleaner`) to help users inspect disk usage, preview safe cleanups, slim Universal `.app` bundles, and refresh macOS caches without risking user data or system stability.

## Core Safety Rules for Agents

1. **Always preview first with `--dry-run --json`.** Never pass `--yes` until you have inspected the `--dry-run` JSON output and obtained explicit user confirmation for the specific items or tasks.
2. **`--dry-run` is the default** for `clean`, `installer`, `slim`, and `optimize`, and `--dry-run` always overrides `--yes`.
3. **Prefer Trash over permanent deletion.** Spacious's CLI moves cleaned caches and installers to the macOS Trash and records undo metadata in History.
4. **Never request admin prompts unattended.** For `optimize`, omit `--include-admin` unless the user explicitly asks to run privileged tasks (such as `dns` `mDNSResponder` reload).
5. **Respect exclusions.** Spacious never touches `/System`, SIP-protected apps, App Store (`_MASReceipt`) apps, running apps, or arbitrary shell strings.
6. **Use `--fake-home <tmp_dir>` for testing.** When verifying workflows in automation or CI, pass a directory inside `/tmp` or `$TMPDIR` with `--fake-home`.

## Standard Workflows

### 1. Check System Health & Disk Space
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner status --json
```
Inspect `disk.free`, `memory.pressure`, `health.cpuPercent`, `health.diskReadBytesPerSec`, `health.netInBytesPerSec`, and `quickReclaimableBytes`.

### 2. Inspect Clean History
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner history --json --limit 10
```

### 3. Preview & Clean Safe Caches
Step 1 — Dry-run preview:
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner clean --dry-run --json
```
Step 2 — After the user reviews and approves the listed items, execute (moves to Trash):
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner clean --yes --json --category appCaches,logs,browser
```

### 4. Find Old Installers (`.dmg`, `.pkg`, `.mpkg`, `.iso`, `.xip`)
Step 1 — Preview all discovered installers and their ages:
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner installer --dry-run --json
```
Step 2 — After confirmation, move installers older than N days to Trash:
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner installer --yes --older-than 30 --json
```

### 5. Slim Universal `.app` Bundles
Step 1 — Preview reclaimable space and check `eligible`, `running`, and `writable`:
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner slim --dry-run --json
```
Step 2 — Warn the user that binary slimming strips non-host slices and replaces the app signature with an ad-hoc local signature. Only after explicit approval (and optionally with `--backup-to-trash`):
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner slim --yes --app "AppName" --backup-to-trash --json
```

### 6. Allowlisted System Maintenance
Step 1 — Inspect the exact allowlisted commands:
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner optimize --dry-run --json
```
Step 2 — After confirmation, run specific safe non-admin tasks:
```sh
Spacious.app/Contents/MacOS/ToolulaCleaner optimize --yes --task quicklook,launchServices --json
```
