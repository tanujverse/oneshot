// OneShot - Cloudflare Worker
// Serves setup.ps1 and apps.json from your GitHub repo on your own domain:
//   https://your-domain/oneshot            -> setup.ps1
//   https://your-domain/oneshot/apps.json  -> apps.json
// Add ONE route in Cloudflare: your-domain/oneshot*
// See docs/HOSTING.md for setup steps.

const GITHUB_USER = "tanujverse"; // <- change this if you fork
const REPO = "oneshot"; // must match your repo name exactly
const BRANCH = "stable"; // only tested code goes here

const RAW = `https://raw.githubusercontent.com/${GITHUB_USER}/${REPO}/${BRANCH}`;
const ROUTES = {
  "/oneshot": { file: "setup.ps1", type: "text/plain; charset=utf-8" },
  "/oneshot/apps.json": { file: "apps.json", type: "application/json; charset=utf-8" },
};

export default {
  async fetch(request) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    const route = ROUTES[path];

    if (route) {
      const upstream = await fetch(`${RAW}/${route.file}`, {
        cf: { cacheTtl: 60, cacheEverything: true },
      });
      if (!upstream.ok) {
        return text(`Could not load ${route.file} (GitHub returned ${upstream.status}). Try again in a minute.\n`, 502);
      }
      return new Response(upstream.body, {
        headers: {
          "content-type": route.type,
          "cache-control": "no-cache",
          "x-content-type-options": "nosniff",
        },
      });
    }

    const home =
      `OneShot - set up a fresh Windows PC with one command\n\n` +
      `Open PowerShell and run:\n\n` +
      `    irm https://${url.host}/oneshot | iex\n\n` +
      `Read the script first: https://${url.host}/oneshot\n` +
      `Source code:           https://github.com/${GITHUB_USER}/${REPO}\n`;
    return text(home, path === "/" ? 200 : 404);
  },
};

function text(body, status = 200) {
  return new Response(body, {
    status,
    headers: { "content-type": "text/plain; charset=utf-8" },
  });
}
