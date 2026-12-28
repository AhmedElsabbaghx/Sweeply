<p align="center"><img src="docs/images/icon.png" width="112" alt="Sweeply icon"></p>

# Sweeply

A native macOS utility that shows what is using your disk, cleans it up only after you review it, and keeps an eye on the Mac from the menu bar. Arabic and English, right-to-left and left-to-right, light and dark. Written in Swift and SwiftUI with no third-party dependencies.

<p align="center"><img src="docs/images/smart-scan.png" width="820" alt="Smart Scan screen"></p>

<p align="center">
  <img src="docs/images/panel-dark.png" width="260" alt="Menu bar panel in English, dark">
  <img src="docs/images/panel-alerts.png" width="260" alt="Menu bar panel with device alerts">
  <img src="docs/images/panel-arabic.png" width="260" alt="Menu bar panel in Arabic, light">
</p>

## What it does

- **Clean up**: system junk, browser caches per profile, Premiere media cache, large and old files, and duplicates compared by content.
- **Space map**: open the disk folder by folder, as a map or a list.
- **Uninstall apps**: finds the files that belong to an app and leaves shared or unverified ones alone.
- **Menu bar panel**: processor, memory, disk, battery, uptime and fans, with alerts when the Mac runs hot, short of memory or low on space.
- **Fan control**: optional, through a small helper you install yourself. It returns the fans to macOS when the Mac gets hot or the app goes quiet.
- **Slowdown measurements**: short before-and-after captures of processor, memory pressure and heat.
- **History**: every cleanup is recorded, and files can be put back from the Trash.

## Safety rules

Deleting files is the risky part of an app like this, so these rules are enforced in code and covered by the checks:

1. Nothing moves until you select it and confirm. Files go to the Trash, and emptying the Trash is a separate, confirmed action.
2. Every file is checked again just before it moves. If it changed since the scan, it is refused.
3. Removing duplicates always leaves at least one verified copy.
4. Credentials, cloud storage, backups, photo and music libraries, mail, messages and projects with Git history are never moved.
5. A partial or saved scan says so, and never selects files for you.

Sweeply has no analytics and makes no network requests.

## Light on the Mac

| State | Processor, share of one core |
| --- | --- |
| Panel closed | under 1% |
| Panel open | about 2% (about 13% before 0.18) |

Measured on an Apple silicon MacBook Pro. Live readings stop whenever their window cannot be seen.

## Build

Requires macOS 14 or later and a Swift 5.10 or newer toolchain. Tested on Apple silicon only.

```sh
zsh build.sh
open build/Sweeply.app
```

Run every check, about a minute. They use their own fixtures and never touch your files:

```sh
zsh test.sh
```

Make a zip to share, in `output/`:

```sh
zsh Scripts/package.sh
```

The app is signed locally and not notarized by Apple. If you download a built copy, macOS blocks the first launch: open System Settings, then Privacy & Security, and choose Open Anyway.

## Project layout

| Path | Contents |
| --- | --- |
| `Sources/Sweeply/Core` | scanning, safety checks, moving and restoring, monitoring |
| `Sources/Sweeply/Views` | SwiftUI screens and the menu bar panel |
| `Sources/Sweeply/App` | app lifecycle and navigation |
| `Sources/FanCore`, `Sources/SweeplyFanHelper` | fan readings and the optional helper |
| `Tests`, `Scripts/checks` | 26 check suites, plus opt-in native and long-run trials |

## Limits

Sweeply is not an antivirus, and the troubleshooting assistant uses fixed local rules, not an AI model. Some folders can only be read after you grant Full Disk Access. Without it, results are marked as partial.
