# Semantius: The Self-Hosted Application Platform

**Define the model. Get the application.**

Describe your entities, fields, rules and permissions, and Semantius gives you
real PostgreSQL tables, a REST API and a complete web app. There are no screens
to assemble and no backend to write. Change the model and the app follows.

Most low-code tools put a UI on top of your database and keep the rules in their
own layer. Semantius puts the rules **inside PostgreSQL**, so the web app, a
script, a SQL client and an AI agent all face the same permissions and the same
validation.

At its core is [`pg_semantius`](https://github.com/semantius/semantius), a
PostgreSQL extension that brings the configurable data model of platforms like
Salesforce or ServiceNow into a database you own.

- **A model, not just tables:** entities and fields carry labels, descriptions
  and relationships; saving one creates or changes the real table at once.
- **Business rules in JsonLogic:** validation, computed fields, rollups, row
  visibility and named filters, written as JSON and enforced by the database.
- **Permissions inside PostgreSQL:** roles and permissions become row-level
  security on every table, with per-row rules such as owner or assignee.
- **Audit trail:** who created and last changed each record, an optional full
  change history, and a log of schema changes.
- **Tasks, comments and files on any record:** built in, and attachable to the
  entities you choose.
- **JWT-based authentication:** sign in with the bundled identity provider or
  bring your own, such as Entra ID, Okta, Keycloak, or Auth0. The token carries
  each user's identity all the way into PostgreSQL, where their permissions apply
  to every request.
- **Three ways to run it:** written in pure SQL and PL/pgSQL, it runs as a
  [Postgres extension](https://github.com/semantius/semantius), as a schema the CLI deploys to Neon and other managed
  hosts, or as the
  [complete self-hosted stack](https://github.com/semantius/semantius-self-hosted)
  with its [model-driven web app](https://github.com/semantius/semantius-app).

[![The Entities catalog in the Semantius web app](https://github.com/semantius/semantius/raw/main/docs/app-grid.png)](https://github.com/semantius/semantius-app)

Everything needed to **self-host Semantius**: a Docker Compose stack that puts an
HTTP API with browsable OpenAPI docs, a web app and an **OIDC identity
provider** in front of a PostgreSQL 18 database carrying the `pg_semantius`
extension.

**Documentation:** this repository has the reference for the version you have
checked out ([below](#documentation)); the
[self-hosting guides on semantius.com](https://www.semantius.com/docs/self-hosted)
walk through the same steps for the current version.

## Quick start

You need Docker with Compose v2. Every image is pulled from a registry; nothing
is built.

```bash
git clone https://github.com/semantius/semantius-self-hosted
cd semantius-self-hosted/variants/docker-compose-bundled-idp
./setup-env.sh         # .env with freshly generated secrets (Windows: setup-env.cmd)
./create.sh            # pull the images, create the database, start (Windows: create.cmd)
```

`create` refuses to run without a `.env`, and `setup-env` writes one with three
generated secrets, never the values `.env.example` carries. The first run takes
more than a minute while the database sets itself up.

Then open **http://localhost:3000/** — the web app. It sends you to sign in,
and while the idp's user table is empty the sign-in page *is* the first-run setup
page: whoever completes it becomes the first administrator and lands back in the
SPA. There is no bootstrap account and no password in the environment.
Complete it straight away.

- **Front door:** http://localhost:3000 — web app at `/`, API at `/rest/`
  (or `/gateway/rest/` for the same API through the idp's authenticating proxy,
  which accepts an API key), docs at `/api-docs/`, identity provider at `/idp/`.
  It is the only published HTTP port — every URL the stack emits carries its
  origin, so PostgREST, Scalar and the idp are deliberately not reachable any
  other way.
- **Sample data:** `NWIND=TRUE` in `.env` loads the Northwind demo. Remove the
  line before `create` for an empty database.
- **Ports** 3000, 5434 and 6432 are published on every interface: fine on a
  laptop; on a server, read [Going to production](#going-to-production).

Setting it up through an AI agent? The steps, and the point where the agent
hands over to you, are in
[`variants/docker-compose-bundled-idp/README.md`](variants/docker-compose-bundled-idp/README.md#for-agents-setting-this-up-for-someone).

Once it runs, give your agent the free
[`business-analyst`](https://github.com/semantius/business-analyst) skill to
build complete business applications, such as a CRM or ITSM, on your instance in
minutes.

## Choose a variant

| Variant | Use it when | Guide |
|---|---|---|
| [`docker-compose-bundled-idp`](variants/docker-compose-bundled-idp/) | the default: the complete stack, signing its own tokens | its [README](variants/docker-compose-bundled-idp/README.md) |
| [`docker-compose-entra-idp`](variants/docker-compose-entra-idp/) | your people sign in with Microsoft Entra ID; the stack runs without its own idp | its [README](variants/docker-compose-entra-idp/README.md), with a script that registers the apps |
| [`dokploy-bundled-idp`](variants/dokploy-bundled-idp/) | you deploy with [Dokploy](https://dokploy.com): one compose file to import | its [README](variants/dokploy-bundled-idp/README.md) |

Each folder is generated from `templates/` and committed, so a clone runs it with
no build step. Change a variant through `.env` and a `docker-compose.override.yml`
beside its compose file, never by editing the generated files: a rebuild or
`git pull` would undo that ([docs/operations.md](docs/operations.md)). Another
issuer, such as Okta or Keycloak, is
[a variant away](docs/identity-provider.md#another-issuer--okta-keycloak-auth0).

## Everyday commands

Every command is a script **inside the variant folder**: `.sh` for bash, `.cmd`
for Windows.

| Script | Does | `docker compose` |
|---|---|---|
| `setup-env` | write `.env` from `.env.example` with generated secrets; in an existing `.env`, replace only a secret that is missing, empty or still the example value | — |
| `create` | **from scratch:** delete **all** volumes (database, fetched keys, certificates), pull the images, start. Prompts when a volume exists; without a terminal it refuses. `-y`, `ASSUME_YES=1` or `CI=true` skip the prompt. A bare argument pins the database tag | `down -v` + `pull postgres` + `up -d --force-recreate --remove-orphans` |
| `up` | pull the images and recreate the **containers**, **keeping the data**: after a change to `.env` or your override | `pull postgres` + `up -d --force-recreate --remove-orphans` |
| `start` / `stop` / `status` | start or stop the existing containers; show them | `start` / `stop` / `ps -a` |
| `destroy` | delete the containers, network and **all** volumes (asks first). The inverse of `create` | `down -v` |
| `jwks-refresh` | re-fetch the issuer's signing keys and restart the API ([Key rotation](docs/operations.md#key-rotation)) | `run --rm jwks-fetch` + `restart postgrest` |

> **Windows:** `start` is a `cmd.exe` builtin, so invoke the script explicitly —
> `.\start.cmd` (bash: `./start.sh`).

### `create` vs `up` — a fresh *container* is not a fresh *database*

The image's first-init scripts (`CREATE EXTENSION`, the authenticator LOGIN,
`anon`, the optional `NWIND` load) run **once per data directory**. Recreating
containers over an existing `pgdata` volume therefore keeps the **old** schema, no
matter how clean the containers are — which is why these are two commands rather
than one command with a flag:

| | wipes the DB? | use it when |
|---|---|---|
| **`create`** | **yes** — `down -v` first, so the image installs itself from scratch | you want a clean database: first run, after changing migrations or init scripts, or to test an image honestly. Prompts when a volume exists (`-y` skips) |
| **`up`** | no — containers only | you changed `.env`, your `docker-compose.override.yml` or your copies of the config files, and want it applied to the **running data** |

`create` is the exact inverse of `destroy`; `up` is `docker compose up
--force-recreate` with the image pull in front of it. A database that still
reflects the previous version after a newer image is the init-once rule too, not
a broken image. Back up first, then apply the schema update
([Upgrades](docs/operations.md#upgrades)); `create` would delete your data:

```bash
docker compose exec -T postgres psql -U postgres -d semantius \
  -c "ALTER EXTENSION pg_semantius UPDATE;" \
  -c "CALL semantius.migrate();"
```

### Pinning a version

`create` and `up` pull every image, the database included. A bare argument pins
the database tag for one run; `SEMANTIUS_DB_VERSION`, `SEMANTIUS_APP_VERSION` and
`SEMANTIUS_IDP_VERSION` in `.env` pin for good:

```bash
./create.sh                  # fresh DB on the published image (tag from .env, default latest)
./up.sh     x.y.z-pg18       # swap the running stack onto that tag, keep the data
```

More in [Upgrades](docs/operations.md#upgrades).

![](https://um2.us/p/7FHGMr00X)

## What's in the stack

A single **Caddy front door** on `WEB_PORT` fans out to the four HTTP services —
the **only** published HTTP port; every URL the stack emits carries the front
door's origin, so that is the only address that is ever correct to use. Only the
data tier (Postgres, PgBouncer) publishes ports of its own, for SQL clients
Caddy cannot front.

```mermaid
flowchart LR
    browser(["browser"])
    sql(["direct database access<br/><i>your app, psql, tooling</i>"])
    caddy["Caddy<br/>:3000"]

    subgraph edge["behind the front door"]
        direction TB
        spa["Frontend App<br/>static build on nginx :80"]
        idp["semantius-idp"]
        scalar["Scalar docs"]
        rest["PostgREST<br/>OpenAPI at /"]
    end

    subgraph data["data tier"]
        direction TB
        pgb["PgBouncer<br/>:6432 · transaction pooling"]
        pg[("Postgres 18 + pg_semantius<br/>:5434")]
    end

    browser --> caddy
    caddy -->|"/"| spa
    caddy -->|"/idp/*"| idp
    caddy -->|"/.well-known/*<br/><i>issuer metadata, at the ORIGIN ROOT</i>"| idp
    caddy -->|"/gateway*<br/><i>rewritten onto /idp/gateway/*<br/>/gateway/rest fronts PostgREST</i>"| idp
    caddy -->|"/api-docs/*"| scalar
    caddy -->|"/rest/*"| rest
    spa -.->|"/rest/* with Bearer jwt<br/>back through Caddy"| rest

    idp -->|"runtime pool, as postgres<br/>schema idp: users, OAuth clients, signing keys"| pgb
    sql -->|"pooled :6432 — as semantius_authenticator<br/>needs the SET LOCAL ROLE pattern"| pgb
    sql -->|"unpooled :5434 — when you need session state<br/>LISTEN/NOTIFY, advisory locks, prepared statements"| pg
    pgb --> pg
    rest -->|"SCRAM as semantius_authenticator<br/>SET ROLE authenticated or anon, per request"| pg
```

Eight containers (compose project `semantius`); only three images are ours, the
rest are stock upstream images. Use the **service** name with `docker compose`,
the **container** name with plain `docker`:

| Service | Container | Image | Host port | Role |
|---|---|---|---|---|
| `semantius` | `semantius-caddy` | [`caddy:2-alpine`](https://github.com/caddyserver/caddy) | **3000** | the front door: every HTTP route below |
| `nginx` | `semantius-app` | [`ghcr.io/semantius/semantius-app`](https://github.com/semantius/semantius-app) | — | the web app, a static build |
| `idp` | `semantius-idp` | [`ghcr.io/semantius/semantius-idp`](https://github.com/semantius/semantius-idp) | — | the bundled OIDC/OAuth issuer, at `/idp` ([details](docs/identity-provider.md)) |
| `postgrest` | `semantius-api` | [`postgrest/postgrest`](https://github.com/PostgREST/postgrest) | — | the HTTP API, at `/rest` and `/gateway/rest` |
| `scalar` | `semantius-docs` | [`scalarapi/api-reference`](https://github.com/scalar/scalar) | — | the API docs, at `/api-docs` |
| `postgres` | `semantius-postgres` | [`ghcr.io/semantius/postgres`](https://github.com/semantius/semantius/tree/main/docker-postgres) | **5434** | PostgreSQL 18 with pg_semantius |
| `pgbouncer` | `semantius-pgbouncer` | [`edoburu/pgbouncer`](https://github.com/edoburu/docker-pgbouncer) | **6432** | pooled SQL for your own apps: `SET LOCAL ROLE` per transaction, no session state ([details](docs/architecture.md#pgbouncer--a-pooled-endpoint-for-external-apps-and-the-idp)) |
| `jwks-fetch` | `semantius-jwks` | [`curlimages/curl`](https://github.com/curl/curl-container) | — | one-shot: downloads the signing keys for the API, then exits |

## Going to production

[docs/operations.md](docs/operations.md#going-live) has the steps and the
override file. In short:

- **Public addresses** in `.env`: `SITE_ADDRESS`, `IDP_BASE_URL`,
  `PUBLIC_WEB_ORIGIN`, `PUBLIC_API_URL`.
- **HTTPS:** publish 80 and 443 instead of 3000, in a
  `docker-compose.override.yml`; Caddy fetches the certificate.
- **Database ports:** 5434 (the `postgres` superuser) and 6432 are open on every
  interface, and ports Docker publishes **bypass `ufw`**. Bind them to
  `127.0.0.1` in the same override file.
- **Secrets** come from `./setup-env.sh`; never copy a laptop's `.env`.
- **Sample data:** remove `NWIND=TRUE` before the first `create`.
- **Email:** `RESEND_API_KEY`, plus a real sender in your copy of the idp config.
- **Versions:** pin them. **Backups:** `pg_dump`, with `.env` kept alongside.
- **Complete the setup page as soon as it is reachable**: until then, whoever
  opens the site first becomes the administrator.

## Documentation

| | |
|---|---|
| [docs/operations.md](docs/operations.md) | going live, backups, upgrades, secrets, key rotation, troubleshooting |
| [docs/architecture.md](docs/architecture.md) | how the stack works, and why it is built this way |
| [docs/identity-provider.md](docs/identity-provider.md) | the bundled identity provider, and using another issuer |
| [docs/discovery.md](docs/discovery.md) | `/.well-known/semantius.json`, the document the CLI configures itself from |
| `.env.example` in each variant | every setting, annotated, with its default |
| [semantius.com/docs/self-hosted](https://www.semantius.com/docs/self-hosted) | step-by-step guides and a [settings reference](https://www.semantius.com/docs/self-hosted/settings) for the current version; where they differ from your checkout, the files win |
| [semantius-cli](https://github.com/semantius/semantius-cli) | the `semantius` command line: `semantius use localhost:3000` |

## Security

Report a vulnerability privately through the repository's
[Security tab](https://github.com/semantius/semantius-self-hosted/security)
("Report a vulnerability"), not in a public issue.

## Contributing

Working on the stack itself (templates, the build, the Dokploy blueprint):
[CONTRIBUTING.md](CONTRIBUTING.md).
