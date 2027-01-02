# Server runbook

## Two hosts since 2027-01-02

| | Iran (ParsPack) | Germany |
|---|---|---|
| Address | `62.3.41.239`, SSH port **41022** | `185.110.191.158`, SSH port 22 |
| Runs | **Zanjir**: API, admin panel, web version, Eitaa mini app | Ham-Ketab, harraf |
| Zanjir there | live | app **stopped**, nginx only forwards to Iran for visitors with old DNS |

Zanjir moved so that players in Iran can play while the country is cut off from the
international internet. Both hosts have the layout below; "Ham-Ketab" and "harraf" lines
are about Germany only.

- **Never start Zanjir's app in Germany again.** Its database is the state of 2027-01-02:
  players would get duplicate pushes and the data would be split. The scripts refuse that host.
- **SSH to Iran from abroad:** port 22 is filtered, and connections are slow (about 30 KB/s)
  and sometimes stall. `scripts/lib_host.sh` has the address, the port and `ship_file`, which
  sends a file in small verified pieces; after a failure, the same command continues.
  HTTPS and Docker Hub are fast from there.
- **DNS:** `amirabbasataei.ir` at ArvanCloud (not proxied, the record points straight at the host),
  `zanjirgame.ir` at ParsPack.
- `/etc/nginx/conf.d/01-realip-oldhost.conf` in Iran trusts the visitor IP Germany forwards.

### While the international internet is cut

| | |
|---|---|
| Keeps working | games, panel, web version, OTP SMS (Kavenegar), Bazaar, Eitaa: all inside Iran |
| Stops | push notifications (Google). They are not sent later |
| Certificates | cannot be renewed. certbot renews from 30 days before the end, so a cut of up to about 30 days is harmless |
| Deploying | only from a machine inside Iran. Docker Hub, Go modules and pnpm need the outside, so build before the cut or from caches |

### Push through a VLESS server (during a cut)

`push-proxy` (Xray, in `/opt/wordchain/compose.yml`, off unless `.env` has `COMPOSE_PROFILES=push-proxy`
and `PUSH_PROXY_URL`) carries only `*.googleapis.com` through the owner's VLESS server. SMS and Eitaa go
out directly. The link is a secret: it lives only in `/opt/wordchain/push-proxy/config.json` on the host.

- Build: `bash deploy/push-proxy/bundle.sh zanjir-push.tar.gz` (needs international internet; the file
  holds the Xray image, so the host downloads nothing).
- Install, from a computer in Iran: copy the file to the host, `tar xzf`, `bash zanjir-push/install.sh`.
  It asks for the link, tests it with Google, and only then restarts the app; it undoes a failed switch.
  Run it again to change the link.
- Off: `bash zanjir-push/install.sh off`.
- Tested 2027-01-02 on the dev machine against a local VLESS server; docs to update once it runs on prod.
- Players' phones must reach Google themselves to receive a push, so during a cut many will not.

### Left to do in Germany

Once its `zanjir*.access.log` shows no more visitors: remove the nginx sites `zanjir` and `zanjirgame`
with their certificates, `/opt/wordchain` and the database `wordchain` (keep a last dump), and
`01-realip-oldhost.conf` in Iran. The original nginx snippets are in `/root/pre-iran/`.

How the shared host is laid out and how to operate it. Design and history:
[`server-plan.md`](server-plan.md). Every file under `/opt/infra` and the
managed nginx files come from [`deploy/host/`](../deploy/host/) in this repo;
edit them here and run `bash scripts/host_sync.sh`.

## Layout

| Path | What |
|---|---|
| `/opt/infra/` | compose `infra` (shared Postgres `infra-postgres`, PostGIS 16-3.5), `bin/`, `templates/`, backup hooks, `ports` registry, `.env` (superuser password) |
| `/opt/wordchain/` | Zanjir: `compose.yml` (app + redis), `.env`, `secrets/fcm-service-account.json`, `web/` (the web version). The folder is `701` so nginx can reach `web/` |
| `/opt/hamketab/` | Ham-Ketab: `compose.yml` (api), `.env`, `web/` (SPA served by nginx), `legacy/` (old checkout the interim API runs from) |
| `/opt/<site>/` | sites made by `new-site`: `compose.yml`, `.env`, optional `web/` |
| `/etc/nginx/conf.d/00-realip-arvan.conf` | generated weekly from ArvanCloud's ranges |
| `/etc/nginx/conf.d/10-common.conf` | maps, rate-limit zones, log format |
| `/etc/nginx/snippets/site-<name>.conf` | a site's locations (shared by its :80 and :443 servers) |
| `/etc/nginx/sites-available/<name>[-https]` | server blocks; `00-default` drops unknown hosts (444 / TLS reject) |
| `/var/backups/infra/{daily,weekly}/` | backups (root-only) |
| `/root/pre-migration/` | one-off dumps/configs from the 2026-10-11 migration — delete after ~1 week |

CLI on the server (all in `/usr/local/sbin`): `new-site`, `site-https`, `site-db`,
`pg-backup`, `pg-restore-test`, `arvan-ips-refresh`.

### Port map

| Port | Bound to | Owner |
|---|---|---|
| 22, 41022 | public | sshd (keys only). 41022 in Iran only (`/etc/ssh/sshd_config.d/10-ports.conf`), for access from abroad |
| 80, 443 | public | nginx |
| 8080 | closed | legacy Zanjir URL — nginx server removed 2026-10-13 (no installed clients); the leftover `ufw allow 8080/tcp` rule can be deleted |
| 5432 | 127.0.0.1 | infra-postgres (`ssh -p 41022 -L 5432:127.0.0.1:5432 root@62.3.41.239` for a GUI client) |
| 18080 | 127.0.0.1 | Zanjir app |
| 13000 | 127.0.0.1 | Ham-Ketab API |
| 14000 | 127.0.0.1 | harraf (`harraf.varaqa.ir`, `dikte.varaqa.ir`; not in this repo) |
| 14001+ | 127.0.0.1 | new sites (`/opt/infra/ports`) |

**Rule: never publish a container port without `127.0.0.1:`** — Docker writes its own
iptables rules and bypasses ufw.

## Deploying

- **Zanjir backend + panel:** `bash scripts/deploy_backend.sh` (builds the panel and the
  image locally, sends it in small verified pieces (`ship_file`), updates `APP_IMAGE`,
  restarts, health-checks). The server never builds images. Rollback: see the script header.
- **Zanjir web version (`zanjirgame.ir/app/`; nginx site `zanjirgame`, same backend):** `bash scripts/deploy_web.sh`, guide in
  [`web-deploy.md`](web-deploy.md).
- **Host config (nginx, timers, scripts, Postgres settings):** `bash scripts/host_sync.sh`
  (`--dry-run` to preview; goes to Iran, without Ham-Ketab's files). nginx is checked with `nginx -t` and reloaded; on failure the
  previous `/etc/nginx` is restored.
- **Admin accounts:** `bash scripts/admin_user.sh <username> [role]` (interactive), or on the
  server non-interactively: `printf '%s\n' "$PW" | docker compose -f /opt/wordchain/compose.yml exec -T app /adminctl create-user <name> owner`.

## Adding a site (e.g. tomorrow's)

The commands show the host in Germany. For the one in Iran use `-p 41022 root@62.3.41.239`.

1. **ArvanCloud** — add the domain, switch its nameservers at the registrar to the two
   Arvan NS it shows, add `A @ → 185.110.191.158` (and `www`), proxy **on**. Wait until
   `dig +short NS <domain>` shows `*.ns.arvancdn.ir`.
2. **Server** — pick a short name (it becomes the DB, role, directory and nginx name):
   ```bash
   ssh root@185.110.191.158
   new-site shop shop.ir www.shop.ir --mode spa      # or --mode proxy | static; --postgis; --dry-run first
   ```
   This creates database + role `shop` (random password), `/opt/shop/{compose.yml,.env,web/}`,
   a loopback port (14000+), `snippets/site-shop.conf` + `sites-available/shop`, and reloads nginx.
   The database is in the nightly backup automatically.
3. **App** — build on your machine and ship:
   ```bash
   docker build --platform linux/amd64 -t shop:$(git rev-parse --short HEAD) .
   docker save shop:<tag> | gzip | ssh root@185.110.191.158 'gunzip | docker load'
   ```
   On the server: put `APP_IMAGE=shop:<tag>` and the app's settings into `/opt/shop/.env`
   (`DATABASE_URL`/`DB_*` are already there; the DB host is `postgres`), then
   `cd /opt/shop && docker compose up -d && docker compose logs -f`.
   Static files: `rsync -a --delete dist/ root@185.110.191.158:/opt/shop/web/`.
4. **Check** — `curl -H 'Host: shop.ir' http://185.110.191.158/` from anywhere, then via the domain.
5. **HTTPS** — once the domain resolves through Arvan: `site-https shop` (see below).
6. Adjust `/etc/nginx/snippets/site-shop.conf` if needed (login rate limit, body size,
   `/api` prefix handling), `nginx -t && systemctl reload nginx`.
   To keep it in git, copy the site's files into `deploy/host/nginx/` (then `install.sh` manages them).

## HTTPS

- **Origin certificate:** `site-https <name>` issues a Let's Encrypt cert via HTTP-01
  (`/var/www/acme`, works through ArvanCloud as long as the edge does not force HTTPS
  before it succeeds) and enables `sites-available/<name>-https`. `certbot.timer` renews;
  a deploy hook reloads nginx. `--dry-run` uses LE staging. Done for `zanjir` (2026-10-11).
- **ArvanCloud edge (panel, per domain):** *HTTPS settings* → enable HTTPS and issue the free
  edge certificate; *Origin/Load balancer settings* → origin protocol **HTTPS** (port 443)
  once the origin cert exists, otherwise HTTP. Only then turn on the edge *HTTP→HTTPS
  redirect*, and later HSTS. The Zanjir :80 server redirects to HTTPS itself when `$edge_proto` (from
  `X-Forwarded-Proto`, else the scheme) is `http` — ACME challenges are exempt, requests the
  edge forwards for HTTPS visitors are not redirected (verified 2026-10-13, no loop).
  Other sites still don't redirect.
- Zanjir client default is `https://`; Android cleartext is allowed only in the debug manifest.

## Backups

- `infra-backup.timer` 00:00 UTC (03:30 Iran): `pg_dump -Fc` of every database +
  `pg_dumpall --globals-only` + hooks in `/opt/infra/backup.d/` (Zanjir's Redis) + `SHA256SUMS`
  + per-table row counts. Keeps 7 daily, 4 weekly (Fridays).
- `infra-restore-test.timer` Fri 01:00 UTC: restores the newest backup into scratch DBs and
  compares tables/row counts (`journalctl -u infra-restore-test`). Run by hand: `pg-restore-test`.
- **Off-server copy (not set up):** `cp /opt/infra/post-backup.d/offsite.sh.example
  /opt/infra/post-backup.d/offsite.sh`, pick rsync-over-SSH or rclone to S3 (ArvanCloud
  Object Storage), `chmod +x`. Credentials stay on the server.
- **Restore a database:**
  ```bash
  B=/var/backups/infra/daily/<stamp>
  cd /opt/<site> && docker compose stop                       # stop the app
  docker exec infra-postgres psql -U postgres -c 'DROP DATABASE <db> WITH (FORCE)' -c 'CREATE DATABASE <db> OWNER <db>'
  # PostGIS sites: docker exec infra-postgres psql -U postgres -d <db> -c 'CREATE EXTENSION postgis'
  docker exec -i infra-postgres pg_restore -U postgres --no-owner --no-acl --role=<db> -d <db> < $B/<db>.dump
  docker compose start
  ```
  ("must be owner of extension" errors on `COMMENT ON EXTENSION` are harmless.)

## Secrets

All root-only (`600`), never in git: `/opt/infra/.env` (Postgres superuser),
`/opt/<site>/.env` (DB password, JWT/app secrets), `/opt/wordchain/secrets/`.
Rotate a DB password: `site-db password <name>` → put it in `/opt/<name>/.env` →
`docker compose up -d`. Everything was rotated on 2026-10-11.

## Security baseline

- ufw: deny incoming except 22, 80, 443 (and 41022 in Iran) (a stale 8080 allow rule may remain; nothing listens). sshd: keys only, `PermitRootLogin prohibit-password`
  (`/etc/ssh/sshd_config.d/00-hardening.conf`).
- nginx: unknown Host → 444, unknown SNI → handshake rejected; real client IP only from
  ArvanCloud ranges ([official list](https://www.arvancloud.ir/en/ips.txt), refreshed weekly by
  `arvan-ips.timer`); `X-Forwarded-For` is overwritten with that IP before reaching apps;
  login/OTP endpoints rate-limited (`admin_login` 5/min, `auth` 20/min per IP).
- 2 GB swap (`vm.swappiness=10`).

## Rollback / recovery

- Locked out of SSH: provider web console → `rm /etc/ssh/sshd_config.d/00-hardening.conf && systemctl reload ssh` / `ufw disable`.
- nginx broken: `nginx -t` shows the file; `/root/pre-migration/etc/nginx` is the pre-2026-10-11 config.
- Bad Zanjir deploy: set the previous `APP_IMAGE` in `/opt/wordchain/.env`, `docker compose up -d app`
  (`docker images wordchain-app` lists the three kept tags).
