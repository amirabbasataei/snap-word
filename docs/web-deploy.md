# Deploying the web version

Puts the web build of the game on `https://amirabbasataei.ir/app/`. What the build contains and leaves out: [`web.md`](web.md). The server itself: [`server-runbook.md`](server-runbook.md).

**State: live since 2026-12-29**, deployed from the branch `web-support`. The app does not link to it anywhere. The first-time steps below are done on the server.

## How it is served

```
browser ─► ArvanCloud ─► host nginx (site zanjir)
                          ├─ /app/…   static files   /opt/wordchain/web/current/app/
                          └─ the rest → 127.0.0.1:18080 (API, WebSocket, panel, /terms …), as before
/opt/wordchain/web/releases/<UTC time>-<commit>/app/    the last three releases
/opt/wordchain/web/current  → releases/<…>              what is live
```

It is on the same domain as the API because the Go server sends no CORS headers. No container, port, database or memory is added: nginx only serves files, and they are compressed before the upload, so the shared CPU does no extra work.

## The other sites on this server

The host also runs Ham-Ketab (`varaqa.ir`) and harraf (`harraf.varaqa.ir`, `dikte.varaqa.ir`; `/opt/harraf`, port 14000, not in this repo). nginx, the CPU, the 2 GB of memory and the disk are shared.

- `deploy_web.sh` writes only to `/opt/wordchain/web`. With `--setup-nginx` it also changes Zanjir's own `snippets/site-zanjir.conf`, and the copy of it in `/opt/infra`.
- **Do not use `host_sync.sh` for the web version.** It installs this repo's nginx files for *every* site, so a change that was made on the server but not brought into git is lost.
- **Until this branch is merged, `host_sync.sh` run from `dev` removes `/app/`**, because `dev` has the older `site-zanjir.conf`. Run `--setup-nginx` again if that happens; the files stay where they are.
- An nginx reload does not drop connections. A wrong config is never loaded: see step 2.

## First time

From the repo root, on a machine with Flutter and SSH access to the server:

0. **Let nginx into the folder** (on the server). `/opt/wordchain` was closed to everyone but root. This lets others pass through, not list it; `.env` and `secrets/` stay root-only.

   ```bash
   chmod o+x /opt/wordchain
   ```

1. **Look first** (changes nothing): sites, containers, free disk and memory, and how the server's `site-zanjir.conf` differs from yours.

   ```bash
   bash scripts/deploy_web.sh --check
   ```

   The difference should be only the `/app/` lines. If there is more, someone edited the file on the server: bring those lines into `deploy/host/nginx/snippets/site-zanjir.conf` and commit.

2. **Add the nginx location.** Shows the difference and asks before it applies anything.

   ```bash
   bash scripts/deploy_web.sh --setup-nginx
   ```

   It stops without changing anything if the server's file matches no commit, or if nginx's config is already broken. It keeps a backup in `/root/nginx-backup/`, tests the config, reloads, and asks every site on the host for its front page before and after. If one answers differently, the old file goes back.

3. **Build without sending** (optional), then **deploy**:

   ```bash
   bash scripts/deploy_web.sh --dry-run
   bash scripts/deploy_web.sh
   ```

4. **Open it on a real iPhone**: `https://amirabbasataei.ir/app/` in Safari, then Share → Add to Home Screen. Try a solo game with sound, sign in, a 1v1 match, and sharing a result.

## Every release

```bash
bash scripts/deploy_web.sh
```

It builds from your checkout, uploads what changed, switches the `current` link in one step, and checks the result on the server and through the CDN. If nginx does not serve the new files, the link goes back by itself.

**Deploy the web version before you register a mandatory release in the panel.** A web player is told to update only once the site serves a newer build number (`docs/app-updates.md`), so with the other order they keep playing the old version against the new server until you deploy.

Back to the previous release, or to a given one from `--check`:

```bash
bash scripts/deploy_web.sh --rollback
bash scripts/deploy_web.sh --rollback 20261229-080715-a1b2c3d
```

## When something goes wrong

| Message | What to do |
|---|---|
| `the CDN still serves an older main.dart.js` | The files are live, ArvanCloud kept an old copy. Purge `/app/` in its panel, and make its cache follow the origin's `Cache-Control` (`no-cache` here). |
| `nginx (user www-data) cannot read /opt/wordchain/web` | The directory is closed to nginx. `chmod o+x /opt/wordchain` lets it pass through without listing; `.env` and `secrets/` must stay root-only (`ls -la /opt/wordchain`). |
| `is not a font this Flutter asks for` | Flutter was upgraded: refresh `client/web/fonts` (`web.md` § Fonts). |
| `Only … MB free on the shared disk` | A release is about 60 MB. Free space first: old Docker images, old backups. |
| `WRONG backend` or `WRONG admin panel` | Not caused by the files. Check `docker compose ps` in `/opt/wordchain`. To take `/app/` out of nginx, restore the backup below. |

**Undo the nginx change** (on the server):

```bash
cp /root/nginx-backup/site-zanjir.conf.<time> /etc/nginx/snippets/site-zanjir.conf
cp /etc/nginx/snippets/site-zanjir.conf /opt/infra/nginx/snippets/site-zanjir.conf
nginx -t && systemctl reload nginx
```

**Remove the web version completely:** undo nginx as above, then `rm -r /opt/wordchain/web`.
