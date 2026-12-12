# Changelog

All notable changes to OneShot are listed here. Versions follow [Semantic Versioning](https://semver.org/).

## [1.2.0] -2026-12-12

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
