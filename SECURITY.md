# Security

OneShot runs as Administrator, so security matters.

## What OneShot does and doesn't do

- It only changes what you tick in the window.
- It downloads apps through winget and drivers from NVIDIA, AMD and Intel's own servers.
- It sends no data anywhere: no telemetry, no analytics.
- It writes a log to `%LOCALAPPDATA%\OneShot\logs\`.

## Check before you run

Open the script URL in your browser to read the exact code that will run. The served file always matches `setup.ps1` on the `stable` branch of this repository.

## Reporting a problem

If you find a security issue, please **don't open a public issue**. Use GitHub's **Security -> Report a vulnerability** on this repository instead, and I'll reply as soon as I can.
