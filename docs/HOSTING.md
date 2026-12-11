# Hosting your own OneShot

There are two ways to serve your copy. Both need your fork on GitHub first, with the repo set to **Public**.

## Branches: `main` and `stable`

Keep two branches:

- `main`: where you edit and test.
- `stable`: what people actually run. Only merge into it after testing.

Point your URLs at `stable`, so a half-finished edit never reaches anyone.

```bash
git checkout -b stable
git push -u origin stable
```

To release a tested change later:

```bash
git checkout stable
git merge main
git push
git checkout main
```

---

## Option 1: GitHub only (no domain needed)

1. In `setup.ps1`, set the CONFIG URLs to your raw GitHub files:
   ```powershell
   ScriptUrl = 'https://raw.githubusercontent.com/<you>/OneShot/stable/setup.ps1'
   AppsUrl   = 'https://raw.githubusercontent.com/<you>/OneShot/stable/apps.json'
   ```
2. Push to `stable`.
3. Run it with:
   ```powershell
   irm https://raw.githubusercontent.com/<you>/OneShot/stable/setup.ps1 | iex
   ```

GitHub caches raw files for about 5 minutes, so changes can take that long to show.

---

## Option 2: Your own domain with Cloudflare (free)

This gives you a short command like `irm https://yourdomain.com/setup | iex`, and the script shows as plain text when the URL is opened in a browser.

### 1. Put the domain on Cloudflare

1. Sign up at [cloudflare.com](https://cloudflare.com) -> **Add a domain** -> choose the **Free** plan.
2. Cloudflare shows two nameservers. At the registrar where you bought the domain, replace its nameservers with those two.
3. Wait until Cloudflare says the domain is **Active** (minutes to a few hours).
4. In **DNS -> Records**, delete any `A`, `AAAA` or `CNAME` record for the bare domain (usually a parking page).

### 2. Create the Worker

1. **Workers & Pages -> Create -> Worker**, name it `oneshot`, click **Deploy**.
2. Click **Edit code**, replace everything with the contents of [`worker.js`](../worker.js).
3. Change `GITHUB_USER` at the top to your GitHub username, then click **Deploy**.

### 3. Connect your domain

1. Open the Worker -> **Settings -> Domains & Routes -> Add -> Custom domain**.
2. Enter your domain (e.g. `yourdomain.com`). Cloudflare creates the DNS record and HTTPS certificate.
3. Turn on **SSL/TLS -> Edge Certificates -> Always Use HTTPS**.

### 4. Point the script at your domain

In `setup.ps1`, set the CONFIG URLs:

```powershell
ScriptUrl = 'https://yourdomain.com/setup'
AppsUrl   = 'https://yourdomain.com/apps.json'
```

Push to `stable`.

### 5. Test

- Open `https://yourdomain.com/setup` in a browser: you should see the script.
- Open `https://yourdomain.com/apps.json`: you should see your app list.
- In PowerShell, run `irm https://yourdomain.com/setup` **without** `| iex`: it should print the script.
- Then run the real command: `irm https://yourdomain.com/setup | iex`

Changes on GitHub show up within about a minute.

---

## Tip: always use `https://`

Type `https://` in the command. Without it, `irm` starts over plain HTTP, where someone on the same network could swap the script.
