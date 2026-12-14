# OneShot

**Set up a fresh Windows PC with one command.** Pick your apps, graphics driver and Windows tweaks in one window, click **Start**, done.

```powershell
irm https://tanujsaini.com/oneshot | iex
```

> Want to read it before running it? Open [tanujsaini.com/oneshot](https://tanujsaini.com/oneshot) in your browser. That is exactly the code that runs.

---

## What it does

OneShot opens a small window with three tabs. **Nothing is ticked by default, and nothing runs until you click Start.**

| Tab | What you can do |
|---|---|
| **Apps** | A table of apps: tick **Install** for what you want, and **Custom setup** on any app whose own installer you want to see (to pick its folder and options). Apps already on the PC say *Installed* and are skipped. Installs come from [winget](https://learn.microsoft.com/windows/package-manager/winget/), the Microsoft Store (installed last, with a sign-in check first) or GitHub releases. |
| **Drivers** | Only shows the graphics cards found in your PC.<br>**NVIDIA**: Game Ready or Studio, latest or one of the last 10 versions, optional clean install, optional NVIDIA App.<br>**AMD**: AMD's official auto-detect installer (latest).<br>**Intel**: Intel Driver & Support Assistant (latest). |
| **Windows tweaks** | **Remove bloatware**: scans first and lists only what is on *your* PC.<br>**Power plan**: switch to Windows' built-in High Performance plan.<br>**Update all apps**: runs `winget upgrade --all` at the end. |

It runs in this order: bloatware -> power plan -> apps -> drivers -> update all. Then it shows a summary and asks if you want to restart.

## Requirements

- Windows 10 (1809 or newer) or Windows 11
- Internet connection
- winget (comes with Windows as "App Installer"; OneShot tries to repair it if missing)
- An account that can approve the Administrator (UAC) prompt

## Is it safe?

You should be careful running scripts from the internet, especially as Administrator. Here's what OneShot does to earn your trust:

- **Open source.** The whole script is one readable file: [`setup.ps1`](setup.ps1). The URL serves the exact file from the `stable` branch of this repo.
- **Asks first.** One UAC prompt at the start. If you say no, nothing changes.
- **You choose everything.** All options start unticked.
- **Official sources only.** Apps come from the winget community repository. Drivers come straight from NVIDIA, AMD and Intel.
- **No tracking.** No telemetry, no analytics, no data sent anywhere.
- **Logged.** Every action is written to `%LOCALAPPDATA%\OneShot\logs\`.

## Bloatware removal, explained

- Only apps **found on your PC** are listed. Items marked **[!]** (Teams, Phone Link, Outlook, Copilot, Xbox, OneDrive) are things some people use, so only remove them if you don't.
- Removed apps are removed **for all users** and from Windows' built-in copy, so **new user accounts don't get them either**.
- OneShot also turns off the setting that silently installs sponsored apps (Candy Crush and similar).
- **Never touched:** Microsoft Store, Calculator, Photos, Notepad, Media Player, Snipping Tool, Terminal, and the Xbox sign-in parts that some Steam/Epic games need.
- Heads-up: big yearly Windows updates sometimes bring a few Microsoft apps back (often Copilot or Outlook). Just run OneShot again and remove them.
- Changed your mind? Everything removed can be reinstalled from the Microsoft Store.

## Make your own OneShot

The app list is a separate file, so you can make OneShot yours without touching the script logic.

1. **Fork** this repo (or click **Use this template**).
2. Edit [`apps.json`](apps.json). Each app is a name plus its winget ID:
   ```json
   { "name": "Spotify", "id": "Spotify.Spotify" }
   ```
   Optional extras:
   - `"scope": "user"` or `"scope": "machine"` for a specific install type
   - Apps whose installer refuses to run as Administrator (like Spotify) are retried automatically as your normal user.

   **Microsoft Store apps** work too. Add `"source": "msstore"` and use the Store ID:
   ```json
   { "name": "WhatsApp", "id": "9NKSQGP7F2NH", "source": "msstore" }
   ```
   Find Store IDs with `winget search whatsapp --source msstore`.

   **Not on winget?** Point OneShot at the app's GitHub releases instead:
   ```json
   { "name": "rustyfiles", "github": "gelenmedya/rustyfiles", "asset": "rustyfiles-win-Setup.exe" }
   ```
   `asset` is the release file name (`*` wildcards allowed). Add `"args": "--silent"` if the installer has a silent switch. These apps are marked "from GitHub, not verified by winget" in the picker.
3. Find winget IDs with:
   ```powershell
   winget search spotify
   ```
   or browse [winstall.app](https://winstall.app). To copy the apps from a PC you already set up: `winget export -o myapps.json`.
4. In `setup.ps1`, change the two URLs in the **CONFIG** block near the top to point at your copy.
5. Host it. See [docs/HOSTING.md](docs/HOSTING.md) for using GitHub directly or your own domain.

You can also run it locally without hosting: download the repo, then run `setup.ps1` from the same folder as `apps.json`.

## Troubleshooting

| Problem | Fix |
|---|---|
| `winget is not available` | Update **App Installer** from the Microsoft Store, then run OneShot again. |
| An app failed | Check the log, then try `winget install --id <ID> --exact` by hand to see the full error. |
| NVIDIA version list didn't load | OneShot opens NVIDIA's driver page instead. This uses the same lookup as NVIDIA's own website; if NVIDIA changes it, please open an issue. |
| AMD installer didn't download | AMD's site sometimes blocks scripts. OneShot opens AMD's driver page so you can download it manually. |
| High Performance failed | Some laptops (Modern Standby) only allow the Balanced plan. |
| Standard (non-admin) Windows account | If someone else types the admin password at the UAC prompt, per-user apps (Discord, VS Code User, Claude) install into *that admin's* account. Run OneShot from an admin account instead. |

## Project files

| File | Purpose |
|---|---|
| `setup.ps1` | The script |
| `apps.json` | The app list |
| `docs/HOSTING.md` | How to host your own copy |
| `worker.js` | Cloudflare Worker that serves the script from your own domain |
| `.github/workflows/lint.yml` | Checks the script and app list on every push |

## Credits

Made by [Tanuj Saini](https://github.com/tanujverse).
If you use or fork OneShot, a link back to this repo is appreciated ⭐

## License

[MIT](LICENSE) © Tanuj Saini. Use it, change it, share it.