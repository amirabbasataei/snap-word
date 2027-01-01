# Deploying the web version

Puts the web build of the game on `https://zanjirgame.ir/app/`. What the build contains and leaves out: [`web.md`](web.md). The server itself: [`server-runbook.md`](server-runbook.md).

**State: live since 2026-12-29**, deployed from the branch `web-support`; on `zanjirgame.ir` since 2026-12-30. The app does not link to it anywhere. The first-time steps below are done on the server.

**Two domains for now.** Only the web version moved. The phone app's API, the admin panel and the store's legal links stay on `amirabbasataei.ir` until a later app update moves them. `amirabbasataei.ir/app/` redirects (302) to the new address. A browser keeps its data per domain, so players from before the move sign in again there, and a guest's local games stay behind.

## How it is served

```
browser ─► host nginx (site zanjirgame; no CDN, the domain's DNS points at the server)
            ├─ /app/…                              static files   /opt/wordchain/web/current/app/
            ├─ /eitaa/…                            the Eitaa mini app, /opt/wordchain/eitaa (docs/eitaa.md)
            ├─ /api/v1/… /terms /privacy /health   → 127.0.0.1:18080, the same backend as amirabbasataei.ir
            ├─ /                                   → /app/
            └─ the rest, /admin and /api/v1/admin included: 404
www.zanjirgame.ir → zanjirgame.ir
/opt/wordchain/web/releases/<UTC time>-<commit>/app/    the last three releases
/opt/wordchain/web/current  → releases/<…>              what is live
```

The API is passed through on this domain because the Go server sends no CORS headers; the build is made with `API_BASE_URL=https://zanjirgame.ir`. No container, port, database or memory is added: nginx only serves files, and they are compressed before the upload, so the shared CPU does no extra work.

## The other sites on this server

The host also runs Ham-Ketab (`varaqa.ir`) and harraf (`harraf.varaqa.ir`, `dikte.varaqa.ir`; `/opt/harraf`, port 14000, not in this repo). nginx, the CPU, the 2 GB of memory and the disk are shared.

- `deploy_web.sh` writes only to `/opt/wordchain/web` (with `--eitaa` to `/opt/wordchain/eitaa`). With `--setup-nginx` it also changes Zanjir's own nginx files (`sites/zanjirgame.conf`, `snippets/site-zanjirgame.conf`, `snippets/site-zanjir.conf`), and their copies in `/opt/infra`.
- **Do not use `host_sync.sh` for the web version.** It installs this repo's nginx files for *every* site, so a change that was made on the server but not brought into git is lost.
- **Until this branch is merged, `host_sync.sh` run from `dev` removes the redirect from `amirabbasataei.ir/app/`**, because `dev` has the older `site-zanjir.conf`. `zanjirgame.ir` itself stays. Run `--setup-nginx` again if that happens.
- An nginx reload does not drop connections. A wrong config is never loaded: see step 2.

## First time

From the repo root, on a machine with Flutter and SSH access to the server:

0. **Let nginx into the folder** (on the server). `/opt/wordchain` was closed to everyone but root. This lets others pass through, not list it; `.env` and `secrets/` stay root-only.

   ```bash
   chmod o+x /opt/wordchain
   ```

1. **Look first** (changes nothing): sites, containers, free disk and memory, and how the server's nginx files differ from yours.

   ```bash
   bash scripts/deploy_web.sh --check
   ```

   If a file differs in a way git does not know, someone edited it on the server: bring those lines into `deploy/host/nginx/` and commit.

2. **Add the nginx site and its certificate.** The DNS of `zanjirgame.ir` and `www` must already point at the server. Shows the difference and asks before it applies anything.

   ```bash
   bash scripts/deploy_web.sh --setup-nginx
   ```

   It stops without changing anything if one of the server's files matches no commit, or if nginx's config is already broken. It keeps a backup in `/root/nginx-backup/`, tests the config, reloads, and asks every site on the host for its front page before and after. If one answers differently, the old files go back. The Let's Encrypt certificate comes from `site-https zanjirgame` and renews itself.

3. **Build without sending** (optional), then **deploy**:

   ```bash
   bash scripts/deploy_web.sh --dry-run
   bash scripts/deploy_web.sh
   ```

4. **Open it on a real iPhone**: `https://zanjirgame.ir/app/` in Safari, then Share → Add to Home Screen. Try a solo game with sound, sign in, a 1v1 match, and sharing a result.

## Every release

```bash
bash scripts/deploy_web.sh
```

It builds from your checkout, uploads what changed, switches the `current` link in one step, and checks the result on the server and from outside. If nginx does not serve the new files, the link goes back by itself.

**Deploy the web version before you register a mandatory release in the panel.** A web player is told to update only once the site serves a newer build number (`docs/app-updates.md`), so with the other order they keep playing the old version against the new server until you deploy.

Back to the previous release, or to a given one from `--check`:

```bash
bash scripts/deploy_web.sh --rollback
bash scripts/deploy_web.sh --rollback 20261230-163711-69dcb63
```

A release from before 2026-12-30 is refused: it calls the API on the old domain, which a browser blocks.

## When something goes wrong

| Message | What to do |
|---|---|
| `visitors get another main.dart.js` | The files are live, but something in front of the server kept an old copy (there is no CDN on `zanjirgame.ir` today). Purge `/app/` there, and make its cache follow the origin's `Cache-Control` (`no-cache` here). |
| `nginx (user www-data) cannot read /opt/wordchain/web` | The directory is closed to nginx. `chmod o+x /opt/wordchain` lets it pass through without listing; `.env` and `secrets/` must stay root-only (`ls -la /opt/wordchain`). |
| `is not a font this Flutter asks for` | Flutter was upgraded: refresh `client/web/fonts` (`web.md` § Fonts). |
| `Only … MB free on the shared disk` | A release is about 60 MB. Free space first: old Docker images, old backups. |
| `WRONG backend` or `WRONG admin panel` | Not caused by the files. Check `docker compose ps` in `/opt/wordchain`. To take `/app/` out of nginx, restore the backup below. |

**Undo the nginx change** (on the server):

```bash
cp -r /root/nginx-backup/<time>/. /etc/nginx/          # the files as they were before that run
nginx -t && systemctl reload nginx
```

Copy the same files to `/opt/infra/nginx/` too (`sites-available/zanjirgame` is `sites/zanjirgame.conf` there), or the next `host_sync.sh` brings the newer ones back. To take only `zanjirgame.ir` offline: `rm /etc/nginx/sites-enabled/zanjirgame{,-https}` and reload.

**Remove the web version completely:** undo nginx as above, then `rm -r /opt/wordchain/web`.
