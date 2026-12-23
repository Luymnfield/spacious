# Spacious

A Mac cleaner and system monitor that shows you everything before it touches anything.
Native SwiftUI, macOS 14 or later, Apple silicon and Intel. Free and open source.

**[Download the latest version](../../releases/latest)** · [toolula.com](https://toolula.com/)

| Light | Dark |
|---|---|
| ![Overview](docs/screenshots/home.png) | ![Overview, dark](docs/screenshots/home-dark.png) |

The dark mode is tuned for long sessions: warm graphite surfaces instead of pure black, warm off-white text instead of pure white, and soft champagne accents.

## At a glance

| | |
|---|---|
| **Clean** | App caches, logs, developer junk, browser caches, old downloads, installers, Trash, large files, System Data |
| **Dev projects** | `node_modules`, `.venv`, `target`, `build` in projects you haven't touched in 30+ days |
| **Uninstall** | Removes an app together with its settings, caches and data. Also finds leftovers of apps you already deleted |
| **Slim apps** | Strips the unused Intel or Apple silicon code from universal apps |
| **Duplicates** | Identical files, compared by content. One copy in every group is always kept |
| **Space map** | Treemap of your home folder. Click a block to go one level deeper |
| **Startup** | Background apps that start at login, with an on/off switch |
| **Maintain** | Flush DNS, rebuild "Open With", reset Quick Look and font caches, restart Finder and Dock |
| **Monitor** | CPU, memory pressure, disk and network I/O, battery, temperature, GPU, mic and camera use, top processes |
| **Tools** | Keep Awake, Clean Screen, Presentation Mode, Screen Off |
| **Recover** | Finds files you deleted by mistake in the Trash, the Safety Vault, Spacious's cleanup history and Time Machine, and puts them back |
| **Menu bar** | All of the above at a glance, plus quick actions. Keeps running after you close the window, using about 18 MB of memory |

Everything you remove goes to the Trash and can be undone from inside the app. When Spacious empties the Trash, items are kept in the Safety Vault for 7 more days.

## Clean

Each category lists what it found and how big it is. Things that regenerate on their own are checked by default. Your own files (Downloads, large files, System Data) never are.

![Clean](docs/screenshots/clean.png)

- **Free up space:** pick 5, 10, 20, 50 or 100 GB and Spacious selects the cheapest set to remove, starting with what regenerates.
- **System Data:** local AI models (Ollama, LM Studio, Hugging Face), iPhone backups, virtual machines, macOS installers, simulators, old Node / Python / Rust versions, package manager caches. Each item says what removing it costs.
- **Commands instead of deleting:** Time Machine local snapshots, unused simulators, Docker images and build cache, Ollama models. Spacious only runs a fixed list of commands and shows the exact command before it runs.
- **Shrink instead of delete:** old dependencies and toolchains can be compressed in place with macOS file compression. Nothing moves.
- **Remembers changes:** see what grew this week and what came back after cleaning. Stays on this Mac.

## Uninstall

The **Installed** tab removes an app with everything it left in `~/Library`. **Leftovers** finds the settings and caches of apps that are already gone. **Duplicates** finds the same app installed twice (the reason Launchpad shows an icon more than once).

![Leftovers](docs/screenshots/uninstall.png)

**Slim** removes the CPU architecture an app doesn't need on this Mac. Running apps, App Store apps and system apps are skipped, and you can keep a backup of the original in the Trash.

![Slim](docs/screenshots/slim.png)

## Duplicates and Space map

| ![Duplicates](docs/screenshots/duplicates.png) | ![Space map](docs/screenshots/spacemap.png) |
|---|---|
| Size first, then a full SHA-256 compare. The newest copy is kept by default, with an option to keep the oldest. | Bigger blocks take more space. Right-click to show in Finder. |

## Startup and Maintain

| ![Startup](docs/screenshots/startup.png) | ![Maintain](docs/screenshots/maintenance.png) |
|---|---|
| Turning an item off only stops it from starting. Items whose app is gone can be removed. | Fixed macOS commands, shown in full before they run. |

## Monitor

![Monitor](docs/screenshots/monitor.png)

- CPU load, disk and network throughput with 3-minute history
- Memory pressure, where the memory goes, and which apps use the most (quit them from the list)
- Battery charge, health, cycle count and power draw. Desktop Macs show "No battery"
- Thermal state and GPU usage
- Whether the microphone or camera is in use right now. Spacious only asks macOS if the device is busy. It never opens the mic or camera, so no permission prompt appears
- Top apps by CPU or memory

Everything here is read-only. Spacious does not install drivers or change fan speeds.

## Tools

![Tools](docs/screenshots/utilities.png)

- **Keep Awake:** stops the display and the Mac from sleeping. Turns off when you switch it off or quit Spacious.
- **Clean Screen:** a black full-screen overlay that ignores clicks and key presses while you wipe the screen and keyboard. Hold ESC or the Unlock button for 1.5 seconds to exit. It also exits by itself after 3 minutes.
- **Presentation Mode:** hides desktop icons for screen sharing. Files stay where they are.
- **Screen Off:** turns the display off now. Move the mouse to wake it.

## Recover

![Recover](docs/screenshots/recovery.png)

Files deleted by mistake are usually still somewhere. Recover (⌘0) looks in all of those places at once:

- **Trash:** your Trash and the trashes on external drives. Search by name and put a file back into any folder. Nothing is ever overwritten.
- **Spacious cleanups:** anything Spacious moved to the Trash goes straight back to where it was.
- **Safety Vault:** when Spacious empties the Trash, items wait here for 7 days before they are really deleted. On by default. Turn it off in Settings, or empty the vault right away from this page.
- **Time Machine:** shows your latest backup and local snapshots, and opens Time Machine at the folder the file used to be in.
- **Other "Recently Deleted":** Photos, Notes, Mail, iCloud Drive, OneDrive, Dropbox and Google Drive keep their own. Spacious links straight to them.

Spacious never reads the raw disk. On Apple silicon Macs every file is encrypted with its own key, so once something is gone from all of these places no app can bring it back.

## Menu bar

| Light | Dark |
|---|---|
| ![Menu bar](docs/screenshots/menubar.png) | ![Menu bar, dark](docs/screenshots/menubar-dark.png) |

Free space, live system status, battery and temperature, mic and camera indicator, top processes, local AI coding agent usage (Claude Code, Codex, Gemini, Antigravity), and one-click tools. Can be turned off in Settings.

**Stays in the menu bar.** Closing the window, ⌘Q or Quit in the Dock keeps the menu bar logo and card available, with no Dock icon. In the background every refresh stops and only runs while the card is open. After ⌘Q, or 10 minutes after you close the window, Spacious switches to a window-less menu bar process. That process uses about 18 MB of memory and 0% CPU when idle. To quit completely, use **Quit** in the menu bar card, or turn off "Keep in Menu Bar After Closing or Quitting" in Settings.

**Open at login.** Turn on "Open at Login" in Settings to start the light menu bar process when you log in, with no window and no scan. You can also turn it off in System Settings › General › Login Items.

## Safety

- Only touches known locations in your home folder. Never system files or protected apps.
- Every path is checked again right before removal.
- Running apps are unchecked automatically.
- Downloads and large files only ever go to the Trash.
- Every clean-up and uninstall can be undone. Anything that couldn't be removed is listed with the reason.
- Emptying the Trash from Spacious keeps everything in the Safety Vault for 7 days first.
- External commands come from a fixed allowlist. Nothing else runs.

## Install

1. Download `Spacious-<version>.dmg` from [Releases](../../releases/latest).
2. Open it and drag Spacious into Applications.
3. The app isn't signed with an Apple Developer ID yet. On first launch, open System Settings › Privacy & Security and click **Open Anyway**.

Step-by-step guide: [Spacious-Install-Guide.pdf](docs/Spacious-Install-Guide.pdf)

Grant **Full Disk Access** if you want Spacious to see the Trash and some protected caches.

From 1.7, Spacious updates itself: it checks once a day and asks before installing. Every update is signed, and one with a wrong signature is never installed. You can turn off automatic checks in Settings, or use **Spacious › Check for Updates…**.

## Command line

The app binary doubles as a CLI. It is dry-run by default.

```bash
S="/Applications/Spacious.app/Contents/MacOS/ToolulaCleaner"
$S status                        # disk, memory, CPU, I/O and what can be cleaned
$S clean --category appCaches    # preview; add --yes to move to Trash
$S installer --older-than 30     # old .dmg / .pkg / .xip files
$S slim --app Figma              # universal apps that can be slimmed
$S optimize --task dns           # allowlisted maintenance tasks
$S status --json                 # machine-readable output
```

## Languages

English, 简体中文, 繁體中文, 日本語, 한국어, Deutsch, Français, Español, Português, Русский. Follows the system language, or pick one in Settings.

## Development

```bash
FAST=1 ./build_app.sh       # build/Spacious.app for this Mac's chip
./build_app.sh              # universal build
./scripts/test.sh           # unit tests (in a temporary fake home) + translation check
swift scripts/e2e.swift     # clicks through the real app (needs Accessibility permission)
./scripts/release.sh 1.6.1  # test, build DMG, tag, publish GitHub release, update toolula.com
```

- UI strings are written as `L("<Chinese source>")`. Translations live in `Localization/translations.json`; `Localization/extract.py --check` lists anything missing.
- Screenshots: `ToolulaCleaner --demo --fake-home <temp dir> --section <page>` shows sample machine info and data instead of yours. Add `--menubar-preview` to open the menu bar popover in a window. `SPACIOUS_APPEARANCE=light|dark` picks the appearance, and `-AppleLocale en_US` the number format.
- Version number: `VERSION`.
- Updates use [Sparkle](https://sparkle-project.org). `release.sh` signs the DMG with the Ed25519 key in the login keychain ("Spacious update signing key"; public key in `Resources/update-public-key.txt`) and uploads `appcast.xml` with the release. Back the key up: without it, installed copies can't be updated.
- Developer ID: when a "Developer ID Application" certificate is in the keychain (or `DEVELOPER_ID` is set), `build_app.sh` signs with it and hardened runtime, and `release.sh` notarizes and staples the DMG. Store the notary login once: `xcrun notarytool store-credentials spacious-notary --apple-id <email> --team-id <team>`.

## License

[Apache License 2.0](LICENSE). The Toolula name, logos and app icons are not covered; see [NOTICE](NOTICE).
