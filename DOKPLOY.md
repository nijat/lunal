# Running Lunal on Dokploy (Docker Compose)

This repository ships a ready-to-use Dokploy setup:

| File | What it is |
| --- | --- |
| `docker-compose.yml` | Three services: `postgres`, `core` (API), `web` (UI + nginx reverse proxy) |
| `docker/core.Dockerfile` | Builds the API, runs Prisma migrations on start, then `node dist/index.js` |
| `docker/web.Dockerfile` | Builds the Vite web app, serves it with nginx, proxies `/api` to core |
| `docker/web.nginx.conf` | SPA fallback, WebSocket/SSE proxying, body size limits, static caching |
| `.env.dokploy.example` | Every environment variable, with comments |
| `docker-compose.local.yml` | Optional override for trying it locally on `localhost:8080` |

```
Internet ─▶ Traefik (Dokploy, HTTPS) ─▶ web (nginx :80)
                                          ├─ /            → React SPA
                                          └─ /api, /daemon, /sandbox-git, /admin/v1, /health
                                                          → core (:4000) ─▶ postgres (:5432)
```

Everything is served from **one domain** (the `web` service). Browsers call the API at the
same origin under `/api`, and sandboxes call the same origin for the daemon WebSocket
(`/api/daemon`) and binary downloads (`/daemon/...`). `postgres` and `core` are never
exposed publicly.

---

## 1. Prerequisites

1. A Dokploy server (v0.7+ recommended, where Compose domains are configured in the UI).
2. A DNS `A` record for your app, e.g. `lunal.example.com` → your server IP.
3. A [Clerk](https://dashboard.clerk.com) application (sign-in). Copy its
   **Publishable key** (`pk_live_...`) and **Secret key** (`sk_live_...`).
4. A GitHub fork or copy of `lunal-cloud/lunal` **containing these deployment files**
   (commit and push them to your fork), because Dokploy clones the repo and builds from it.

## 2. Create the Compose service in Dokploy

1. **Create → Compose**.
2. **Source**: GitHub (or Git) → pick your fork/branch containing these files.
3. **Compose Path**: `./docker-compose.yml` (Dokploy's default).
4. Turn on **Create .env file** (under the Git source settings) if shown.
5. Open the **Environment** tab, paste `.env.dokploy.example`, and fill in the required
   values:

   | Variable | Value |
   | --- | --- |
   | `POSTGRES_PASSWORD` | Any strong password using **letters and digits only** (it is embedded in `DATABASE_URL`) |
   | `WEB_ORIGINS` | `https://lunal.example.com` (no trailing slash) |
   | `SANDBOX_API_URL` | `https://lunal.example.com` (same as above for the single-domain setup) |
   | `CLERK_SECRET_KEY` | `sk_live_...` (or `sk_test_...`) |
   | `CLERK_PUBLISHABLE_KEY` | `pk_live_...` (or `pk_test_...`) — also baked into the web build |
   | `CREDENTIALS_ENCRYPTION_KEY` | Output of `openssl rand -base64 32` |

   Keep `TRUST_PROXY=2` (Traefik → nginx → core) and `BILLING_ENABLED=false`.
   Everything else is optional (see `.env.dokploy.example`).

   > Changing `CLERK_PUBLISHABLE_KEY` or `VITE_API_URL` requires a **redeploy**, because they
   > are compiled into the web bundle. Variables are interpolated by Docker Compose from the
   > `.env` file Dokploy writes next to `docker-compose.yml`.

## 3. Add the domain

In the Compose service: **Settings → Networking → Domains → Add domain**

| Field | Value |
| --- | --- |
| Service | `web` |
| Host | `lunal.example.com` |
| Container port | `80` |
| HTTPS / Certificate | On (Let's Encrypt) |

Do **not** add a domain for `core` or `postgres` unless you need previews (below).
Dokploy attaches `web` to `dokploy-network` automatically and routes Traefik to port 80.

Optional task previews: point a wildcard DNS record `*.preview.example.com` at the server,
add a domain `*.preview.example.com` for service **`core`** on container port **`4000`**,
and set `PREVIEW_BASE_URL=https://preview.example.com`. Leave all of that out if you don't
need live preview links.

## 4. Deploy

Click **Deploy**. Dokploy builds `core` and `web` from the repo, starts Postgres, waits for
it to be healthy, runs `prisma migrate deploy` automatically in the `core` entrypoint, then
starts the API and finally nginx.

First deploy takes a few minutes (pnpm install + Vite build). Check:

- `core` container logs end with `core running on http://localhost:4000`
- `https://lunal.example.com/health` returns `{"status":"ok"}`
- `https://lunal.example.com` loads the Lunal sign-in page

## 5. Post-deploy configuration

- **Clerk**: in the Clerk dashboard add `lunal.example.com` as an allowed origin/domain
  for your instance so sign-in works from your domain.
- **Sign in** on the app, then connect a sandbox provider (Modal, Daytona, Vercel, E2B, …)
  and your agents in the app's settings. Lunal runs sandboxes on *your* provider accounts
  and your own agent subscriptions.
- **GitHub App** (optional): callback URL `https://lunal.example.com/github/callback`,
  permissions Contents read/write, Pull requests read/write, Metadata read, with
  "Request user authorization (OAuth) during installation" and "Expire user authorization
  tokens" enabled. Then set `GITHUB_APP_SLUG`, `GITHUB_APP_CLIENT_ID`,
  `GITHUB_APP_CLIENT_SECRET`, `GITHUB_APP_PRIVATE_KEY` (use `\n` for newlines) in the
  Environment tab and redeploy.
- **Sandbox daemon**: the `core` image compiles `lunal-daemon` for x64 Linux and serves it
  from `/daemon/local/linux-x64` (`DAEMON_DIR=/app/daemon-bin`), so sandboxes whose image
  doesn't ship the daemon — e.g. **Boat**, which boots its own Ubuntu base — download it at
  start instead of failing with `lunal-daemon isn't installed in this sandbox's image.`
  For arm64/musl sandboxes or providers running Mac/Windows machines (Instabox), publish all
  targets to R2 instead.
- **Cloudflare R2** (recommended, optional): uploads, students' documents, saved work of
  paused sandboxes and daemon binaries for every target/architecture need R2
  (`R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET`). Without it,
  Linux x64 sandboxes still work using the daemon baked into `SANDBOX_IMAGE` or the one
  served by `core`; upload features stay off.

## 6. Operations

- **Update**: merge upstream into your fork and push, then click **Redeploy** in Dokploy
  (or enable Autodeploy). New Prisma migrations are applied automatically on start.
- **Data**: Postgres lives in the named Docker volume `postgres-data` (prefixed by Dokploy
  with the project name). Use Dokploy **Volume Backups** or `pg_dump` inside the `postgres`
  container for backups. Anything in `CREDENTIALS_ENCRYPTION_KEY` is required to decrypt
  stored provider keys — back the key up alongside the database.
- **Logs**: Dokploy's Compose → Logs viewer, one container at a time (`core`, `web`,
  `postgres`).
- **Scaling**: this compose assumes a single `core` replica (in-memory terminal/daemon
  sessions, one migration runner). Keep `core` at one instance.

## 7. Troubleshooting

| Symptom | Likely cause / fix |
| --- | --- |
| `core` exits immediately with `Invalid environment configuration` | A required variable is missing or malformed; the log lists each field (e.g. `CREDENTIALS_ENCRYPTION_KEY` must decode to exactly 32 bytes, base64). |
| `core` logs `Clerk is not configured ... auth is disabled` | `CLERK_SECRET_KEY` or `CLERK_PUBLISHABLE_KEY` missing/invalid. Fix in Environment, redeploy. |
| `502`/`504` on `/api/*` | `core` is still starting/unhealthy. Check its logs; the `web` container waits for `core`'s healthcheck, so it may not have started yet. |
| API answers `403` / origin errors after sign-in | `WEB_ORIGINS` must exactly match the browser origin (`https://lunal.example.com`, no trailing slash, correct scheme). |
| Terminal or live output doesn't stream | WebSockets/SSE are proxied by nginx; if you put Cloudflare in front, keep WebSockets enabled and don't cache `/api`. |
| `P1000`/connection errors in migrations | Wrong DB password, or special characters in `POSTGRES_PASSWORD` broke the URL. Use letters and digits, or change `DATABASE_URL` manually in the compose file. |
| Sandboxes can't connect (`daemon_unreachable`) | `SANDBOX_API_URL` must be the public HTTPS URL reachable from the sandbox provider's cloud (not `localhost`), and DNS/TLS must be working from the internet. |
| Boat (or any image without the daemon): `lunal-daemon isn't installed in this sandbox's image.` | The sandbox couldn't download the daemon. On a current `core` image `DAEMON_DIR=/app/daemon-bin` serves it at `/daemon/local/linux-x64` — check `https://lunal.example.com/daemon/local/linux-x64` returns a binary, and that `SANDBOX_API_URL` is reachable from Boat. For non-x64/musl/Mac/Windows sandboxes configure R2. |
| Web shows old key/URL after env change | `CLERK_PUBLISHABLE_KEY` and `VITE_API_URL` are build-time values; trigger a redeploy/rebuild. |

## 8. Try it locally (optional)

```sh
# Postgres password and URLs must point at localhost:8080 for a local run
cp .env.dokploy.example .env   # then edit: WEB_ORIGINS/SANDBOX_API_URL=http://localhost:8080
docker compose -f docker-compose.yml -f docker-compose.local.yml up -d --build
open http://localhost:8080/health
```

Note: sign-in needs real Clerk keys and your local origin (`http://localhost:8080`) allowed
in Clerk; without valid keys the API boots with auth disabled and signed-in routes return
`503`.
