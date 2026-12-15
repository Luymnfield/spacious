# Toolula Trim 
https://toolula.com/

A safe, fast cleaner for macOS (native SwiftUI app, macOS 14+).
It scans first and shows you everything; nothing is removed until you confirm. Items go to the Trash by default and every clean-up can be undone.

![Toolula Trim overview](docs/screenshots/home.png)

## Screenshots

| | |
|---|---|
| ![Dev project junk](docs/screenshots/clean.png) **Clean** — every category with sizes; tick what to remove | ![Uninstall](docs/screenshots/uninstall.png) **Uninstall** — the app plus its settings, caches and data |
| ![Space map](docs/screenshots/spacemap.png) **Space map** — see what fills your disk, click into folders | ![Duplicates](docs/screenshots/duplicates.png) **Duplicates** — identical files, one copy always kept |
| ![Startup items](docs/screenshots/startup.png) **Startup** — turn background apps on or off | ![Memory](docs/screenshots/memory.png) **Memory** — pressure, breakdown and the apps using the most |

## Features

- **Clean**: app caches, logs and crash reports, developer junk (Xcode / Homebrew / npm / pip, etc.), browser caches, old files in Downloads, Trash, large files
- **Dev project junk**: `node_modules`, `.venv`, `target`, `build` and similar folders in old projects (only when the matching project file is next to them; projects changed in the last 30 days are unchecked by default)
- **Space map**: a treemap showing what takes up your disk; click into folders level by level
- **Duplicate files**: compares size first, then full content (SHA-256); at least one copy per group is always kept; files inside dev projects are unchecked by default
- **Startup items**: lists background programs that run at login / startup, with an on/off switch; items whose program no longer exists can be removed
- **Uninstall apps**: moves the app together with its settings, caches and data to the Trash; also finds leftovers of apps that were already deleted. Apps in subfolders of Applications, on the Desktop and in Downloads are listed too
- **System Data**: shows what macOS counts as "System Data": AI models (LM Studio, Hugging Face, Ollama, Chrome's on-device model), iPhone and iPad backups, virtual machines (Parallels, VMware, UTM, VirtualBox, Tart), macOS installers, Android emulators and system images, old Node / Rust / Python / Ruby versions, and download caches (uv, Bun, pnpm, Maven, Go, Gradle, Conda). Only caches that download again on their own are selected by default; each item says what removing it costs and how long it has been untouched
- **Commands macOS uses for its own space**: Time Machine local snapshots (asks for the admin password), unusable iOS simulators, old simulator runtimes, unused Docker images, containers, volumes and build cache, and Ollama models. Only a fixed list of commands can run, each is shown before it runs, and nothing else is ever executed
- **Look inside before removing**: each folder shows its five largest contents; right-click to hide an item for good (a "Show hidden" link brings them back); projects and System Data can select everything untouched for 30, 60, 90, 180 or 365 days
- **Shrink instead of removing**: old project dependencies, old toolchain versions and Xcode archives can be compressed in place with macOS's own file compression. Every file stays where it was; folders with hard links, or that change during compression, are left alone
- **Remember changes** (on by default, stays on this Mac): shows what grew this week, which items are new, and what came back after cleaning
- **Weekly summary and weekly auto clean** (both optional, off by default): a notification when 2 GB or more appeared in a week; auto clean removes only caches that regenerate on their own, never while you use the window, and never runs commands
- **Menu bar** (optional): free space in the menu bar, with Open, Full Scan and Free up space
- **Shut down simulators at power off** (optional), so macOS doesn't wait for them
- **Projects on external drives** (optional): also looks in Developer, Projects, Code, dev, src and workspace folders at the top of external drives, never on Time Machine or network drives
- **For scripts**: `"Toolula Trim.app/Contents/MacOS/ToolulaCleaner" --json` prints every category as JSON and removes nothing
- **Free up space**: pick 5, 10, 20, 50 or 100 GB and the set that costs least to remove is selected for you: first what regenerates on its own, largest first, then more only if needed. Your own files are never selected automatically, and nothing is removed until you confirm
- **Low space warning** (optional, in the settings menu): a notification when the disk drops below 20 GB or 5% free, once, until space comes back
- **Purgeable space** is shown under the disk, so you know how much of the free space macOS still has to clear first
- **Duplicate apps**: finds apps that exist in several places (another copy on the Desktop, old versions, apps built by development projects), which is why Launchpad shows the same icon more than once; keeps one copy of each and moves the rest to the Trash
- **Memory**: memory pressure, where memory goes, and the apps using the most (can be quit)
- **Undo**: every clean-up and uninstall can be put back; anything that couldn't be handled is listed with the reason
- **10 languages**: follows the system language or choose one in Settings; switches instantly
- **Fast**: parallel `getattrlistbulk` scanning; a full scan takes about 0.3 seconds

## Safety

- Only touches allowed locations in your home folder (caches, logs, etc.); never system files or protected apps (such as Safari)
- Every item's location is checked again right before it is removed
- Running apps and browsers are unchecked automatically; Downloads and large files are unchecked by default and are only ever moved to the Trash

## Build and install

```bash
./build_app.sh          # builds build/Toolula Trim.app
./scripts/install.sh    # installs it into Applications
./scripts/make_dmg.sh   # packages build/ToolulaTrim-<version>.dmg
```

Builds a universal app (Apple silicon + Intel) by default; `FAST=1 ./build_app.sh` builds only for this Mac's chip, which is quicker. The version number lives in the `VERSION` file.

## Release

```bash
./scripts/release.sh 1.2.0
```

Runs the tests, builds the universal DMG, updates the version in the installation guide and prints it to PDF again, tags the release and publishes it on GitHub. It then updates the download data (version, size, SHA-256, link) of toolula.com/apps/trim in the website repository, the same way Toolula PDF does; the website also syncs once a day. Add `--notes "…"` for your own release notes or `--no-site` to leave the website alone.

## Download

Download the DMG from [Releases](../../releases), open it and drag Toolula Trim into Applications.
The app is not yet signed with an Apple Developer ID, so macOS blocks the first launch: go to System Settings › Privacy & Security and click "Open Anyway".

Installation guide: [docs/Toolula-Trim-Install-Guide.pdf](docs/Toolula-Trim-Install-Guide.pdf) (source: `docs/guide/install-guide.html`, printed to PDF with Chrome).

## Screenshots for the README

`ToolulaCleaner --demo` shows example machine info (MacBook Pro 16-inch, M4 Max, 128 GB memory, 2 TB disk) and example apps on the Memory page, so screenshots don't reveal the real machine. Combine it with `--fake-home <temp folder>` and `--section <page>`.

## Tests

```bash
./scripts/test.sh           # unit tests (run in a temporary fake home folder) + translation check
swift scripts/e2e.swift     # end-to-end test that opens the real app and clicks real buttons (needs Accessibility permission)
```

## Translations

UI text is written in the code as `L("<source text>")`. The source text (Simplified Chinese) is used as the key, and translations into the other languages live in `Localization/translations.json`.
`Localization/extract.py --check` reports missing translations, and the build warns about them automatically.

## Icon

The icon is generated by `scripts/make_icon.swift` (the chameleon shape comes from `Resources/icon_source.png`):

```bash
swift scripts/make_icon.swift Resources/icon_source.png Resources   # writes Resources/toolula_trim_icon.png
```

Then resize it with `sips` and package it with `iconutil -c icns` into `Resources/AppIcon.icns`.

## License

Toolula Trim is licensed under the [Apache License 2.0](LICENSE). The Toolula name, logos and app icons are not covered by the license; see [NOTICE](NOTICE).
