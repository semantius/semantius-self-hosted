# How the stack works

The design and the reasons behind it. For running it — going live, backups,
upgrades, troubleshooting — see [operations.md](operations.md); for the bundled
identity provider, [identity-provider.md](identity-provider.md).

## What is in it

Auth is part of the stack rather than a prerequisite for it: the bundled `idp`
service issues the bearer tokens and publishes the keys PostgREST validates them
against, so a fresh `create` is a complete, self-hosted system with nothing to
register anywhere.

**Every image is pulled from a registry — nothing here is built from source.** A
fresh clone of this repo plus Docker is the whole prerequisite list. Everything
the database needs (extension install, roles, `pg_hba`, the authenticator LOGIN,
optional demo data) is baked into the `ghcr.io/semantius/postgres` image, so the
database side mounts nothing from the host. The only host files the stack reads
are the sibling [`Caddyfile`](../templates/Caddyfile) and [`semantius-idp-config/`](../templates/semantius-idp-config/) —
deliberately plain, editable files — the ones a runnable variant carries beside
its compose file. The [Dokploy variant](../variants/dokploy-bundled-idp/README.md) embeds all
of them instead, so a one-click deploy really is just one compose file.

> Semantius itself — the extension, the migration framework and the CLI — lives in
> [semantius/semantius](https://github.com/semantius/semantius). This repo is only
> the deployment stack; it consumes the published images.

The single front door, and every service behind it, are in the README's
[What's in the stack](../README.md#whats-in-the-stack).

## Services in detail

**`nginx` (the web app).** Static web app (nginx). **SPA only** — it proxies
nothing; reach it through `semantius`. Runtime config is written to `config.js`
(`window.__ENV__`) at container start from its `VITE_*` env by the image's
`gen-config.sh`, so one image serves every environment — but only the names on
that script's canonical list are emitted, so a **new** `VITE_*` setting needs an
app image that knows it.

**`semantius` (Caddy, the front door).** Routes `/` → the SPA, `/rest/*` →
PostgREST, `/api-docs/*` → Scalar (both prefixes stripped), `/idp/*` and
`/.well-known/*` → the idp (prefix **kept**), `/gateway*` → the idp,
**rewritten** onto `/idp/gateway` so the caller's URL stays short (safe only
because the idp's session cookie is host-wide — see `cookiePath` in
[`semantius-idp-config/config.jsonc`](../templates/semantius-idp-config/config.jsonc)).
`/gateway/rest/*` therefore reaches **the same PostgREST** as `/rest/*`, with
the idp's API-key→JWT exchange in front of it — and, because the idp session
cookie is host-wide, a signed-in browser authenticates there automatically,
which is what makes the Scalar docs' "Test Request" work with no credential to
paste. One rule supports that: `@pgrstDocsAccept` collapses the
four-content-type `Accept` header Scalar generates down to `application/json`,
without which PostgREST answers `406 PGRST116` on every multi-row endpoint.
Routes live in the sibling [`Caddyfile`](../templates/Caddyfile); after a
change, `docker compose restart semantius` (in a variant folder, change your own
copy — see [Customising the idp
config](operations.md#customising-the-idp-config)).

## Images, tags and pulls

Every image except `postgrest` comes from a registry on a floating tag (`latest`,
or `2-alpine` for Caddy), and nothing watches the registry: the stack moves to a newly published
image only when its containers are **recreated**. `create` and `up` pull every
image first: the services through `pull_policy: always`, and `postgres` through
an explicit `docker compose pull postgres` in the script (its pull policy is
`DB_PULL_POLICY`, default `missing`, so a locally built image survives
`--no-pull`). `start`, `docker compose restart`, a reboot and a
`restart: unless-stopped` recovery all reuse the image the container already
has. Dokploy never runs the script, so its blueprint defaults `DB_PULL_POLICY`
to `always` and every deploy re-pulls `postgres` like the rest; see the
[Dokploy README](../variants/dokploy-bundled-idp/README.md#after-the-first-deploy).
`postgrest` is pinned to a fixed version in the compose file, because a new major
version can stop the API from starting. `scalar` floats and neither has a version
variable, so changing either means an `image:` line in your
`docker-compose.override.yml`.

## The web app's self-hosted mode

> **The SPA's control plane is opt-OUT.** The `nginx` service sets
> `VITE_CONTROL_PLANE_URL: " "` — a **single space**, and it is load-bearing.
> Unset *or empty* leaves the image's cloud default in place, which sends the app
> to `api.semantius.cloud` for a tenant lookup and fails to boot when self-hosted;
> a whitespace value survives the runtime-env filter and trims to `""` in the app,
> selecting self-hosted mode. Don't "tidy" it away — the comment in
> `docker-compose.yml` says the same thing next to the line.
>
> **Same shape, second setting.** `VITE_BACKEND_TYPE` picks the user menu, and
> unset *or empty* means `cloud` — the hosted account/billing entries, which do
> not exist here. The compose defaults it to `self_hosted`, which renders
> `/idp/account` and `/idp/admin`, the pages the bundled idp serves. It is a
> variable rather than pinned because a stack without the bundled idp has no
> such pages: the Entra variant sets `custom`, which needs
> `VITE_UI_CUSTOMIZER` to carry a JSON user menu. Anything else is a blocking
> config error at boot.

## The three per-installation secrets

Three secrets are per-installation. **You do not normally set them yourself:**
`./setup-env.sh` (`setup-env.cmd` on Windows) generates all three when it creates
`.env`, and `up`/`create` refuse to run without a `.env` — so a stack that was
started the documented way already has unique values. The Dokploy blueprint
generates the same three per deployment. What follows is what they protect, and what a **hand-copied**
`.env.example` leaves you holding.

| Secret | Value in `.env.example` | Generate one by hand | If you leave the example's |
|---|---|---|---|
| `IDP_SECRET` | `dev-only-idp-secret-change-me-…` | `openssl rand -base64 48` | Anyone with the default can forge idp **sessions** and decrypt the stored **JWT signing keys** — i.e. mint tokens PostgREST accepts. ⚠️ **Ordering trap:** it must be right **before first run.** Rotating it later logs everyone out and makes the stored signing keys undecryptable (treat that as a key rotation, not a config tweak) — which is exactly why `setup-env` generates it at `.env` creation rather than warning you afterwards. |
| `POSTGRES_PASSWORD` | `postgres` | `openssl rand -hex 24` | Full-DBA access to the database for anyone who can reach `POSTGRES_PORT`. |
| `SEMANTIUS_AUTHENTICATOR_PASSWORD` | `devpassword` | `openssl rand -hex 24` | The login PostgREST uses; with `PGBOUNCER_PORT` published, anyone who can reach it gets the same database access as the API's `authenticated` role. |

**Hex, not base64, for the two passwords.** Both are spliced into connection URLs
(the idp's `DATABASE_URL`, PostgREST's `PGRST_DB_URI`) which pgbouncer's
entrypoint re-parses with a naive `grep`/`cut` parser, so they must avoid
`@ : / ? #` and spaces — and `openssl rand -base64` emits `/` and `+`.
`IDP_SECRET` is read straight from the environment and never parsed as a URL, so
base64 is fine there.

`setup-env` repairs an **existing** `.env` rather than replacing it: a secret
that is missing, empty or still the `.env.example` value gets a fresh one, and
every other value is left alone. To change a secret on a live stack, see
[Changing secrets](operations.md#changing-secrets): the two passwords are baked
into the database by init scripts that run once per data directory, so they
change in the database too.

**Not `.env`-driven — hardcoded in the compose:**

- `POSTGRES_USER` — always `postgres`.
- `IDP_CONFIG_DIR` (`/config`) and `IDP_SCHEMA_NAME` (`idp`) — pinned in the
  compose so a stray host value cannot redirect the container to another
  configuration or another schema.
- `VITE_CONTROL_PLANE_URL` (a single space) — puts the web app in self-hosted
  mode, per the note above.
The `postgrest`, `nginx` and `semantius` services also set fixed operational env
(`PGRST_*`, `VITE_API_BASE_URL`, `VITE_CONTROL_PLANE_URL`, …) inline; those are
documented by comments in `docker-compose.yml` and rarely need changing.

## The `jwks-fetch` service — why it exists

PostgREST validates each request's OIDC bearer token by checking its RS256
signature against the issuer's **JWKS** (public signing keys). But PostgREST
**cannot fetch a JWKS from a URL** — its `jwt-secret` only accepts *inline JSON*
or a *file path* (`@/path`).

`jwks-fetch` bridges that gap: a tiny one-shot `curl` container that, at stack
startup, downloads the JWKS **once** into a shared volume file (`/jwks/jwks.json`)
which PostgREST then reads via `PGRST_JWT_SECRET=@/jwks/jwks.json`. It runs as root
so it can write the fresh named volume, writes the file world-readable (PostgREST
runs as a different user), and PostgREST `depends_on` it with
`service_completed_successfully`.

**Which URL it fetches:**
- If **`JWKS_URL` is set** → it fetches that directly. It **defaults** to the
  bundled idp reached in-network, `http://idp:3000/idp/.well-known/jwks.json`.
  That is explicit rather than derived on purpose: the `jwks_uri` the idp
  advertises in its discovery document is built from its *public* base URL
  (`localhost:3000`), an address this container cannot resolve.
- If **`JWKS_URL` is empty** → it fetches **`VITE_OAUTH_CONFIG`** (the OIDC discovery
  document) and extracts its `jwks_uri`. That is the **external-issuer** path:
  point `VITE_OAUTH_CONFIG` at your issuer and blank `JWKS_URL`, and the SPA and
  the server both flow from the one setting. "Blank" means *present and empty* in
  `.env` — the compose defaults it with `${JWKS_URL-…}` rather than
  `${JWKS_URL:-…}`, so an empty value is honoured instead of quietly taking the
  bundled default back.

It `depends_on` the `idp` being **healthy**, so the default fetch cannot race the
issuer's startup.

- **Fail-closed:** if the issuer or discovery document is unreachable at boot (or the
  discovery document has no `jwks_uri`), `jwks-fetch` exits non-zero and PostgREST
  won't start.
- **Key rotation:** the JWKS is fetched **once per start**. When the issuer
  rotates signing keys, refresh them on demand with **`./jwks-refresh.sh`**
  (Windows: `jwks-refresh.cmd`) — it re-fetches `JWKS_URL` and restarts
  PostgREST so it re-reads the file (a ~1s API blip; the DB stays up). A restart is
  required rather than a reload signal because the key comes from the
  `PGRST_JWT_SECRET` env var, and PostgREST does **not** re-read env-var config on a
  config reload (`SIGUSR2` / `NOTIFY pgrst 'reload config'`).


  When to run it, and on what schedule: [Key rotation](operations.md#key-rotation).


## Volumes

| Volume | Mounted by | Holds |
|---|---|---|
| `pgdata` | `postgres` | the database cluster (survives stop/start; removed by `destroy`) |
| `jwks` | `jwks-fetch` (rw), `postgrest` (ro) | the fetched `jwks.json` |
| `caddy_data` | `semantius` | ACME account + issued certificates (only used when `SITE_ADDRESS` is a real domain) |
| `caddy_config` | `semantius` | Caddy's autosaved config |

## Auth model (how a request flows)

End to end, with the bundled issuer:

```mermaid
sequenceDiagram
    participant SPA as Web app (/)
    participant IDP as idp (/idp)
    participant Caddy
    participant PGRST as PostgREST

    SPA->>IDP: authorization_code + PKCE S256
    Note over IDP: signs an ES256 access token carrying<br/>"role": "authenticated" — a static claim,<br/>jwt.claims in semantius-idp-config/config.jsonc
    IDP-->>SPA: access token
    SPA->>Caddy: GET /rest/* with Authorization Bearer jwt
    Caddy->>PGRST: proxied
    Note over PGRST: verifies ES256 vs /jwks/jwks.json<br/>reads the .role claim<br/>SET ROLE authenticated
```

That static `role` claim is the whole integration: without it PostgREST falls back
to `anon` and every data request is *permission denied*. An **external** issuer has
to be configured to emit the same claim.

The token's `aud` is the **fixed URI** `semantius://api` (`jwt.audience`,
defaulted from `IDP_JWT_AUDIENCE`) — deliberately independent of the issuer
host, so tokens verify the same on every domain the stack is reached on.
`PGRST_JWT_AUD` is deliberately left unset — `rbac.uid()` enforces the audience
**in the database**, and only when `_settings.jwt_aud` is seeded (off by
default). If you seed it, seed it with exactly the `IDP_JWT_AUDIENCE` value.

PostgREST logs in as **`semantius_authenticator`** (SCRAM, `NOSUPERUSER
NOINHERIT`) and `SET ROLE`s per request:

- **Valid bearer token** → PostgREST validates the signature against `jwks.json`,
  reads the `role` claim (key `.role`) and does `SET ROLE authenticated`,
  publishing the payload to `request.jwt.claims`. `rbac.uid()` reads that, requires
  `role='authenticated'` + a non-empty `sub`, and RLS takes over.
- **No / invalid token** → `SET ROLE anon`. `anon` has schema `USAGE` only (no
  table grants), so any data request fails with *permission denied* before RLS is
  even consulted.

The roles (`authenticated`, `semantius_user`, `semantius_authenticator`) are
created by the extension itself; the `semantius/postgres` image's baked init scripts only
flip `semantius_authenticator` to LOGIN+password and add the `anon` role — this
stack mounts nothing.

### The OpenAPI docs are public, the data is not

`PGRST_OPENAPI_MODE=ignore-privileges` makes PostgREST emit the **full** spec for
the token-less docs request (so Scalar renders every endpoint) while `anon` still
can't read a single row. `PGRST_OPENAPI_SECURITY_ACTIVE=true` adds a JWT bearer
scheme so the docs show an **Authentication** panel — paste `Bearer <token>` from a
signed-in session, or call `/gateway/rest` with an API key
([Minting a token without a browser](identity-provider.md#minting-a-token-without-a-browser)).

## PgBouncer — a pooled endpoint for external apps (and the idp)

PgBouncer pools **two logins**, both configured through the single
`DATABASE_URLS` variable (edoburu/pgbouncer's comma-separated multi-user form —
its entrypoint writes one `userlist.txt` entry per distinct user, so nothing has
to be mounted):

- **`semantius_authenticator`**, published on **`localhost:6432`** for apps that
  speak SQL to the database directly instead of going through PostgREST — the
  same role PostgREST uses, so the identical RBAC/RLS rules apply;
- **`postgres`**, the **idp's runtime pool** (its `DATABASE_URL`). Not published
  — it is reached in-network as `pgbouncer:5432`.

Two things that parser earns: every password spliced into `DATABASE_URLS` must be
**URL-safe** (no `@ : / ? #` or spaces), and `IGNORE_STARTUP_PARAMETERS` has to
list **`search_path`** alongside the image's default `extra_float_digits` —
PgBouncer *rejects* an unknown startup parameter with a fatal
`unsupported startup parameter`, and the idp's driver sends a `search_path` as a
best-effort convenience (every query it emits is schema-qualified, so ignoring it
changes nothing). Without that line every idp query through the pooler dies at
connect.

The published endpoint:

```
postgresql://semantius_authenticator:${SEMANTIUS_AUTHENTICATOR_PASSWORD}@localhost:${PGBOUNCER_PORT}/${POSTGRES_DB}
```

Transaction pooling returns the server connection to the pool at every `COMMIT`, so
the client **must** scope its identity to the transaction — the `SET LOCAL ROLE`
pattern documented in [`pgdocker/README.md`](https://github.com/semantius/semantius/blob/main/pgdocker/README.md):

```sql
BEGIN;
SET LOCAL ROLE authenticated;                             -- transaction-scoped
SELECT set_config('request.jwt.claims', $1::text, true);  -- LOCAL; inject BEFORE any rbac call
-- … queries …
COMMIT;
```

Session-level `SET ROLE` / `set_config(…, false)`, `LISTEN`/`NOTIFY`, session
prepared statements and advisory locks do **not** survive transaction pooling —
never use them on this endpoint.

**What deliberately does *not* go through it:**

- **PostgREST** keeps its direct `postgres:5432` connection: it depends on
  `LISTEN`/`NOTIFY` (`PGRST_DB_CHANNEL_ENABLED=true`) to pick up the CLI's schema
  reloads, which transaction pooling breaks.
- **The CLI / `deno task migrate`** connects directly on **5434** — migrations run
  DDL and session-level state.
- **The idp's own migrations, CLI and cleanup job** use a second, direct URL
  (`DATABASE_URL_ADMIN` → `postgres:5432`): they hold *session* advisory locks,
  which a transaction pooler does not preserve. Only its ordinary runtime traffic
  goes through the pool.

## Start ordering (why the healthchecks look paranoid)

The idp is the first service in this stack that connects to Postgres over TCP
**without a retry loop of its own**, and it exposed a race the others had been
papering over:

- `postgres`'s healthcheck is `pg_isready -h 127.0.0.1`. The `-h` is
  load-bearing — a bare `pg_isready` uses the unix socket, which starts answering
  during the image's **first-init** phase while the server still runs with
  `listen_addresses=''` and refuses every TCP client. On a fresh volume that gap
  is over a minute. `start_period` covers the init without counting failures.
- the idp's own healthcheck probes **`/idp/readyz`**, not `/idp/healthz`.
  `healthz` is liveness ("the process is up") and answers 200 while the database
  is still unreachable; `readyz` checks config, database, migrations *and* the
  signing key. `jwks-fetch` waits on the idp being healthy before downloading the
  keys, and it is a one-shot — if it fires too early it fails, and `create` fails
  with it.
- `jwks-fetch`'s curl adds `--retry-all-errors` so a 5xx from an
  almost-ready issuer is retried, not just a refused connection.

Both probe URLs carry the `/idp` prefix, because under a sub-path that is where
those endpoints live — a probe of the origin root would report a healthy container
as failing.
