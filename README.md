<p align="center">
  <img src="Resources/icon-1024.png" width="128" alt="Maintain My Mac icon">
</p>

<h1 align="center">Maintain My Mac</h1>

<p align="center">
  <b>An open-source CleanMyMac alternative for macOS.</b><br>
  A free, native app that keeps your Mac clean, private and fast.<br>
  One scan finds junk, threats, slowdowns, unused apps and clutter. You decide what gets fixed.
</p>

<p align="center">
  <a href="https://github.com/Open-Productivity-Apps/Maintain-My-Mac/releases/latest"><b>Download for macOS</b></a>
  · macOS 14 or later · Apple silicon and Intel
</p>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/checkup-dark.webp"><img src="docs/screenshots/checkup-light.webp" width="880" alt="Checkup: one card per area with what can be improved"></picture>
</p>

---

## Install

1. Download the `.dmg` from the [latest release](https://github.com/Open-Productivity-Apps/Maintain-My-Mac/releases/latest).
2. Open it and drag **Maintain My Mac** into **Applications**.
3. The first time you open it, macOS may say it can't verify the developer, because builds aren't notarized by Apple yet. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

## Screenshots

<table>
  <tr>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/junk-dark.webp"><img src="docs/screenshots/junk-light.webp" alt="System Junk: caches, developer files, package caches, logs and Trash, grouped with sizes"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/threats-dark.webp"><img src="docs/screenshots/threats-light.webp" alt="Threat Check: startup items rated high, medium or low with the reason"></picture></td>
  </tr>
  <tr>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/privacy-dark.webp"><img src="docs/screenshots/privacy-light.webp" alt="Privacy: rules for unused cookies and old history, per-browser items, plus system traces"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/maintenance-dark.webp"><img src="docs/screenshots/maintenance-light.webp" alt="Maintenance: flush DNS, rebuild Launch Services, reset QuickLook and more"></picture></td>
  </tr>
  <tr>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/permissions-dark.webp"><img src="docs/screenshots/permissions-light.webp" alt="App Permissions: switched-off permissions, unused apps and deleted apps still listed"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/startup-dark.webp"><img src="docs/screenshots/startup-light.webp" alt="Login Items: disable, enable or remove every startup item at once"></picture></td>
  </tr>
  <tr>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/battery-dark.webp"><img src="docs/screenshots/battery-light.webp" alt="Battery: condition, maximum capacity, cycle count, power draw, apps using significant energy and care tips"></picture></td>
    <td><picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/disk-dark.webp"><img src="docs/screenshots/disk-light.webp" alt="Storage: SMART health, used and free space, drive details, volumes and care tips"></picture></td>
  </tr>
</table>

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menubar-dark.webp"><img src="docs/screenshots/menubar-light.webp" width="340" alt="Menu bar panel: CPU, memory, free disk space, network and battery"></picture><br>
  <sub>The menu bar panel. Screenshots show sample data and follow your GitHub light or dark theme.</sub>
</p>

## What it does

| Module | What you get |
| --- | --- |
| **Checkup** | Scans every module at once and shows one card per area. Switch on what you want fixed and press **Run**. |
| **Battery** | Condition and maximum capacity as System Settings reports them, cycle count against the battery's rating, charge in mAh, power draw, time left, temperature and charger. Lists the apps using significant energy, gives care advice that follows the readings, and shows everything macOS reports about the battery, charger and power settings. |
| **Storage** | The startup disk's SMART health, used and free space (including what macOS can purge), the drive behind it, FileVault and TRIM, every mounted volume, care advice, and everything `diskutil` and System Information report. |
| **System Junk** | User caches, logs and crash reports, Xcode build products and simulators, package-manager caches (Homebrew, npm, pip, Cargo, Gradle…), saved window state, Mail attachment copies, iPhone/iPad firmware files, device backups, damaged preference files, and the Trash on every drive. |
| **Privacy** | Per-browser history, cache and cookies for Safari, Chrome, Edge, Brave, Vivaldi, Opera, Arc and Firefox, plus recent-items lists, QuickLook thumbnails, Terminal history and the clipboard. **Smart cleaning** removes only cookies you haven't used for a week, a month or three months, and only history older than that, so you stay signed in to the sites you use. Sites you list are always kept. Bookmarks can be removed too, but are never ticked for you. |
| **App Permissions** | Finds privacy permissions you no longer need: ones switched off in System Settings, ones held by apps you haven't opened in 6+ months, and entries left behind by deleted apps. Resets them the way the − button in System Settings does. |
| **Threat Check** | Audits everything that starts automatically (launch agents and daemons, cron jobs) and the code signatures of your apps. Flags tampered or unsigned programs, scripts that download and run code, items that pose as Apple, and startup items left behind by uninstalled apps. |
| **Maintenance** | Flush DNS, reindex Spotlight, rebuild Launch Services, reset QuickLook, clear font caches, thin Time Machine snapshots, verify the startup disk, reset home-folder permissions, run macOS's periodic scripts and speed up Mail. Tasks that need admin rights share one password prompt. |
| **Login Items** | Shows which app each launch agent and daemon belongs to, explains what agents and daemons are, and turns them on or off or removes them, one by one or all at once. Apple's own items are never touched. |
| **Memory** | Live RAM composition, swap, pressure history and leak detection, with an illustrated explanation of each reading. Explains why swap stays after memory is freed. **Free Up Memory** lists every app with its helper processes and quits or reopens the ones you pick, then shows how much app memory, compressed memory and swap came back. |
| **App Updater** | Finds newer versions from each app's own update feed (Sparkle), the Mac App Store and Homebrew casks, when you press Check. Homebrew apps upgrade in place. |
| **Dependencies Updater** | Finds outdated Homebrew formulae and casks and global npm packages, and updates the ones you pick. Python virtual environments and conda environments are listed separately; updating one asks first, with a 7-second pause so the warning gets read. |
| **Uninstaller** | Search apps or companies, filter by company (all of Microsoft's apps at once), hide system apps or show ones unused for 3+ months, and sort by last used, name or size. Each app shows its share of the disk. Removes an app together with its support files, or **resets** it (clears its data and keeps the app). App Store apps go through Finder, which asks for your password. **Leftovers** finds files of apps that were deleted without an uninstaller. |
| **Large & Old Files** | Big files filtered by size, age and kind, grouped by type, and a **Downloads** review. |
| **Duplicates** | Byte-for-byte identical files. When one copy is in Downloads and another is filed elsewhere, the download is ticked; otherwise the oldest copy is kept. |
| **Storage Map** | Each folder as a bubble sized by the space it takes, next to a list. Click a bubble to go deeper; tick what you don't need. |
| **Shredder** | Overwrites files with random data before deleting them. |
| **Menu bar** | Live CPU, memory, disk, network and battery health, with Checkup and Free RAM one click away. |
| **Alerts** | With the window closed, the app keeps running in the menu bar and tells you when memory pressure stays high (with the apps using the most and **Free Up Memory**) or when junk passes a size you choose (with **Clean Now** and **Review**). It can open at login, and every alert can be switched off in Settings. |
| **Settings** | Themes after isiddharthasharma's site (Modern, Classic, Frutiger Aero) with separate colour palettes from MyBI, light or dark mode, and accessibility: text size, contrast, colour-blind correction, saturation, inverted colours, typeface, reduced motion and focus rings. |

## Safety first

- **Nothing is removed without review.** Every module lists exactly what it found, and nothing goes until you press the button.
- **Recoverable by default.** Anything that could matter (app leftovers, device backups, large files, duplicates, removed startup items) goes to the **Trash**. Only things apps rebuild on their own, like caches and logs, are deleted outright.
- **Careful defaults.** Only cookies you haven't used for a month are ticked, and only history older than a month. Bookmarks, all-cookies, device backups, Xcode archives, simulators and caches over 5 GB are listed but left unticked. Before old cookies or history are removed from a browser's database, a copy of it goes to the Trash.
- **Never touched:** saved passwords, open tabs, system files, and anything protected by System Integrity Protection.
- **Honest about limits.** Threat Check is a heuristic audit of how Mac malware persists, not a virus-signature database. On SSDs, the Shredder can't guarantee that old copies of blocks are gone; FileVault keeps those encrypted.
- **No accounts, no telemetry.** Everything runs on your Mac. It goes online only when you press Check in App Updater or Dependencies Updater: App Updater asks each app's own update feed, Apple's public App Store lookup and Homebrew; Dependencies Updater asks Homebrew, npm and PyPI.

## Requirements

- macOS 14 Sonoma or later. The app follows your light or dark appearance and accent colour, and picks up Liquid Glass controls on macOS 26 and later.
- **Full Disk Access** is recommended so the app can see Safari data, Mail downloads, device backups and the Trash. You can grant it during onboarding or in System Settings › Privacy & Security.

## Build from source

You need Xcode 16 or later, or a Swift 6 toolchain.

```sh
git clone https://github.com/Open-Productivity-Apps/Maintain-My-Mac.git
cd Maintain-My-Mac
./build.sh release            # → build/Maintain My Mac.app
open "build/Maintain My Mac.app"
```

- `./build.sh debug` builds a debug copy.
- `UNIVERSAL=1 ./build.sh release` builds one app for both Apple silicon and Intel (needs Xcode).
- `swift scripts/make-icon.swift` redraws the app icon.
- `scripts/render-screenshots.sh` redraws the screenshots above from sample data, in light and dark (needs `cwebp`).

## Releases

Pushing a tag such as `v26.0.1` runs the [Release workflow](.github/workflows/release.yml). It builds a universal app on a GitHub-hosted Mac and publishes a `.dmg` and its SHA-256 checksum to the release for that tag.

If the repository has the `APPLE_CERTIFICATE`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`, `APPLE_ID`, `APPLE_PASSWORD` and `APPLE_TEAM_ID` secrets, the app is signed with that Developer ID and notarized. Without them, it's ad-hoc signed.

## Project layout

```
Sources/MaintainMyMac/
  App/         entry point, app state, sidebar navigation
  Services/    scanners and actions (junk, privacy, threats, maintenance, files, memory…)
  Views/       one view per module plus shared components
  Utilities/   design system, theme, formatting, shell and file helpers
Resources/     app icon and entitlements
scripts/       icon generator, screenshot renderer
docs/          README screenshots
.github/       release workflow
```

## Not affiliated

Maintain My Mac is an independent open-source project. It isn't affiliated with or endorsed by MacPaw, the maker of CleanMyMac; the name is used only to describe what kind of app this is.

## Contributing

Issues and pull requests are welcome. Please keep new cleaning rules conservative: anything that isn't certain to be regenerated should go to the Trash and be unticked by default.

## License

[MIT](LICENSE) © The Maintain My Mac Contributors
