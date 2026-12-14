# Changelog

All notable changes to OneShot are listed here. Versions follow [Semantic Versioning](https://semver.org/).

## [1.3.0] - 2026-12-14

- Added Microsoft Store apps: WhatsApp, NVIDIA Control Panel, HP Smart, HP app, Dolby Access, Movies & TV (33 apps)
- New: Microsoft Store apps can be listed in apps.json with `"source": "msstore"`; they install last
- If the Microsoft Store refuses an install because nobody is signed in, OneShot asks: sign in and retry, skip Store apps, or quit
- New look: big rainbow OneShot title, PC info panel (OS, CPU, GPU, RAM, uptime) and a black background
- Redesigned picker window: light and minimal, one accent colour, underlined tabs, a table of apps with status, live selected count
- Bigger tick boxes; click anywhere on an app's row (or press Space) to tick it
- New per-app "Custom setup" tick: opens that app's own installer to choose folder and options
- Installs show a progress bar, a spinner with elapsed time, and how long each app took
- When an install fails, winget's own error output is saved in the log
- Clicking inside the OneShot window no longer pauses installs (QuickEdit is turned off for that window)
- Faster scan: no separate catalog update, installed-apps check runs in the background, no extra check per app
- NVIDIA: new "Use NVIDIA's own installer" option to choose driver components yourself
- NVIDIA: GPU names now match NVIDIA's product list (fixes "not matched" on e.g. RTX 4070), and falls back to NVIDIA's own installer if the silent install fails
- Fixed Tailscale (wrong ID case); IDs with the wrong case are now retried automatically
- Removed the Ultimate Performance option; High Performance now uses Windows' built-in plan and checks that it really switched

## [1.2.0] - 2026-12-12

- Added Visual C++ Redistributable x64 and x86
- Added rustyfiles (installed from GitHub releases) - 27 apps total
- New: apps that aren't on winget can be installed from GitHub releases (`github` + `asset` in apps.json)
- Fixed: apps that refuse to install as Administrator (like Spotify) now retry automatically as the normal user
- Clearer message when an installer fails winget's safety check (hash mismatch)

## [1.1.0] - 2026-12-11

- Added Git, GitHub Desktop and Spotify to the app list (24 apps)
- OneShot now lives at `tanujsaini.com/oneshot`

## [1.0.0] - 2026-12-11

First release.

- One-command setup: `irm https://tanujsaini.com/oneshot | iex`
- Window with Apps, Drivers and Windows tweaks tabs (text menu fallback)
- 21 apps via winget, listed in `apps.json`
- NVIDIA driver: Game Ready / Studio, last 10 versions, clean install, NVIDIA App
- AMD Adrenalin auto-detect and Intel Driver & Support Assistant
- Bloatware scan and removal for all users, blocks sponsored app installs
- High / Ultimate Performance power plans
- Update all apps, log file, summary, restart prompt