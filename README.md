<p align="center"><img src="docs/images/icon.png" width="112" alt="Sweeply icon"></p>

# Sweeply

A native macOS utility that shows what is using your disk, cleans it up only after you review it, and keeps an eye on the Mac from the menu bar. It opens in the language of the Mac, Arabic or English, right-to-left or left-to-right, light or dark. Written in Swift and SwiftUI with no third-party dependencies.

<p align="center"><img src="docs/images/smart-scan.png" width="820" alt="Smart Scan screen"></p>

<p align="center"><img src="docs/images/system-junk.png" width="820" alt="System Junk screen with sizes per category"></p>

<p align="center"><img src="docs/images/panel-opening.gif" width="440" alt="The menu bar panel opening from its icon"></p>

<p align="center">
  <img src="docs/images/panel-dark.png" width="260" alt="Menu bar panel in English, dark">
  <img src="docs/images/panel-alerts.png" width="260" alt="Menu bar panel with device alerts">
  <img src="docs/images/panel-arabic.png" width="260" alt="Menu bar panel in Arabic, light">
</p>

## What it does

- **Smart Scan**: one scan that sizes the junk and also checks protection settings, unused apps, startup services and the Trash.
- **Clean up**: app and developer caches, logs, Xcode device files, leftovers of AI tools, browser caches per profile, Premiere media cache, large and old files, and duplicates compared by content.
- **Maintenance and security**: shows whether macOS protections such as disk encryption and the firewall are on, and runs repairs like clearing the DNS cache or rebuilding the Spotlight index when you ask.
- **Space map**: open the disk folder by folder, as a map or a list.
- **Uninstall apps**: finds the files that belong to an app and leaves shared or unverified ones alone. Sorts by size or last use, and lists apps not opened for six months.
- **Startup items**: what starts with the Mac, who signed it, and services whose program is gone.
- **Menu bar panel**: processor, memory, disk, network speed, battery, uptime and fans, with alerts when the Mac runs hot, short of memory or low on space.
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
| Panel open | 2 to 5%, depending on what else is running (about 13% before 0.18) |

Measured on an Apple silicon MacBook Pro. Live readings stop whenever their window cannot be seen.

## Build

Requires macOS 14 or later and a Swift 5.10 or newer toolchain. Built and tested on macOS 27 with Apple silicon.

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
| `Tests`, `Scripts/checks` | 28 check suites, plus opt-in native and long-run trials |

## Limits

Sweeply is not an antivirus, does not update other apps, and does not look for similar photos. The troubleshooting assistant uses fixed local rules, not an AI model. Some folders can only be read after you grant Full Disk Access. Without it, results are marked as partial.

## Developer

Designed and developed by [Ahmed Elsabbagh](https://github.com/AhmedElsabbaghx). See the [changelog](CHANGELOG.md) for what each version added.

## License

Copyright © 2026 Ahmed Elsabbagh.

Sweeply is free software under the [GNU General Public License](LICENSE), version 3 or later. You may use, study, change and share it. If you share a changed version, it has to stay under the same license with its source code available. It comes with no warranty.
