# Contributing

Working on the stack itself, rather than running it. Running it starts at the
[README](README.md).

## Templates are what you edit. Variants are what you run.

The stack is written **once**, in [`templates/`](templates/) — with each
variant's own extras in [`templates/variants/`](templates/variants/). Every
folder under [`variants/`](variants/) is **generated** from them by `./build.sh`,
which subtracts the parts a variant does not include. Never hand-edit a file
under `variants/` — the next build overwrites it; the one file there that is
yours is `.env`, which a rebuild never touches.

Each variant is named **`<platform>-<identity provider>`**, so a name says what
it targets and who signs the tokens (the list is in the
[README](README.md#choose-a-variant)). Combinations that don't exist yet —
`dokploy-entra-idp`, a build without the database — are a `variant.json` away,
not a fork.

```
templates/
├── docker-compose.yml   the stack — one file, every variant comes from it
├── Caddyfile
├── .env.example
├── semantius-idp-config/
├── compose-scripts/     up, create, stop, setup-env… — the compose RUNTIME,
│                        copied into every runnable variant; dokploy has no use
│                        for it, being a single self-contained file
└── variants/            per-variant inputs: variant.json, header.txt, README.md, …
```

To build:

```bash
npm install            # once — the generator's only dependency is `yaml`
./build.sh                 # rebuild every variant (Windows: build.cmd)
./build.sh docker-compose-entra-idp    # just one
```

The generated folders are **committed**, so a clone can run a variant without
Node. Edit `templates/`, rebuild, commit the result.

**How a variant subtracts from the stack.** A variant is not a fork — it is the
one stack minus the parts it does not include, and the parts say so themselves:
`x-semantius-feature: <name>` on a compose node, `# >>> feature:<name>` …
`# <<< feature:<name>` around a region of any text file. The manifest
(`templates/variants/<variant>/variant.json`) and the marker rules are documented
once, at the top of [`scripts/build.mjs`](scripts/build.mjs).

Anything else in `templates/variants/<variant>/` is copied into the output verbatim —
that is how each variant's `README.md` reaches its folder, `setup-entra.ps1` the
`docker-compose-entra-idp` one, and `template.toml` and `meta.json` the Dokploy one.

The build then **validates** what it produced: the compose parses, no
`depends_on` or `reverse_proxy` names a removed service, no removed service
survives as a hostname, every required variable has exactly one line in the
generated `.env.example`, and each embedded file round-trips byte for byte back
to its source. A typo in a manifest fails the build rather than shipping a
silently defaulted variant.

**Shell scripts must stay executable.** `build.mjs` writes generated `.sh` files
as 0755, but git on Windows (`core.fileMode=false`) does not see that bit. For a
new script, set it in the index once: `git update-index --chmod=+x <file>`.

## The Dokploy blueprint

[`variants/dokploy-bundled-idp/`](variants/dokploy-bundled-idp/) is generated like the others, from the shared stack plus
[`templates/variants/dokploy-bundled-idp/`](templates/variants/dokploy-bundled-idp/) (that variant's own `template.toml`
and `meta.json`). Deploying it is described in its
[README](variants/dokploy-bundled-idp/README.md). The transform:

- **strips every `ports:`** — a blueprint publishes nothing; Dokploy's Traefik
  routes to a service by name;
- **strips every `container_name:`** — fixed names collide across deployments;
- **embeds every bind-mounted file** — the `Caddyfile` and each
  `semantius-idp-config/*.jsonc` (discovered, not listed) — in a top-level `configs:` block
  with inline `content:`, so the blueprint needs no files beside it
  (`mounts = []` in `template.toml`). `$` is escaped as `$$` there so compose
  leaves Caddy's own `{$SITE_ADDRESS::80}` and the idp's `${env:…}` placeholders
  alone — each is resolved by its own reader;
- **drops `read_only:` from a service that gains such a config** — compose
  delivers an inline `content:` config by *writing it into* the container
  filesystem and refuses outright on a read-only one. That costs the `idp` its
  `read_only` in the blueprint and nothing else: `cap_drop`, `no-new-privileges`
  and the tmpfs survive;
- **validates the result** and fails loudly: no leftover ports, container names,
  custom networks or bind mounts; no read-only service carrying an inline config;
  every embedded file must round-trip back to its source and be mounted at the
  path its service expects; every `${VAR:?…}` the compose requires must be
  supplied by `template.toml`; the `[[config.domains]]` service must exist.

| File | What it is |
|---|---|
| `variants/dokploy-bundled-idp/docker-compose.yml` | the stack, portless, with the Caddyfile and the idp config embedded |
| `variants/dokploy-bundled-idp/template.toml` | copied from `templates/variants/dokploy-bundled-idp/`: Dokploy variables (`${domain}`, generated passwords, a generated `IDP_SECRET`), the env written to the deployment's `.env`, and the domain → `semantius`:80 mapping |
| `variants/dokploy-bundled-idp/meta.json` | copied from `templates/variants/dokploy-bundled-idp/` — gallery card: id, name, description, logo, links, tags |
| `variants/dokploy-bundled-idp/import.base64.txt` | the compose **and** `template.toml` as one base64 string, to paste into Dokploy's **Import** box — the only path in a stock instance that runs `template.toml` without publishing a gallery |

**Publishing it to a gallery:** fork
[github.com/Dokploy/templates](https://github.com/Dokploy/templates) and copy the
folder to `blueprints/semantius/` (add `logo.svg` — the build prints a reminder
while it is missing from the repo root), then point your instance at the fork as
a custom templates repo. Check that repository's contribution rules for which
files a blueprint folder may contain before including the variant's `README.md`.

## Developing against this stack

The image is built from `docker-postgres/`
in [semantius/semantius](https://github.com/semantius/semantius) — that repo's
`docker-postgres/build.sh` packages your working tree and tags it `:latest`, and
its `docker-compose/test.sh` drives this stack against it. Both `create` and `up`
take **`--no-pull`** so they use that local tag instead of overwriting it with a
fresh pull; a version tag names a *published* image, so it cannot be combined
with `--no-pull`.

The database CLI (`deno task …`, not the `semantius` command-line tool) lives in
[semantius/semantius](https://github.com/semantius/semantius); that repo ships an
[`.env.pgrest`](https://github.com/semantius/semantius/blob/main/.env.pgrest)
profile pointing it at this stack on port 5434:

```bash
deno task connect --env pgrest                 # test the DBA connection
deno task migrate --apps test --env pgrest     # deploy more apps on top of _core
```

`_core` is already installed (by the extension), so `migrate` only deploys the
apps you name. After each migration the CLI fires `NOTIFY pgrst, 'reload schema'`,
which the running PostgREST picks up automatically (`PGRST_DB_CHANNEL_ENABLED=true`).

### A first administrator for CI or a throwaway stack

The setup page is a plain form, so a test can create the administrator with no
browser — the semantius-idp smoke test does exactly this. **Only for CI and
disposable stacks:** on a real installation the owner creates the account and
chooses the password themselves, because whoever submits the form first owns
the deployment.

```bash
PW="$(openssl rand -hex 16)"
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:3000/idp/setup \
  -H 'origin: http://localhost:3000' \
  --data-urlencode email=admin@example.com --data-urlencode firstName=Ada \
  --data-urlencode lastName=Admin --data-urlencode password="$PW" \
  --data-urlencode confirmPassword="$PW"      # 303 = created and signed in
```

## The docs site repeats facts from this repo

[semantius.com/docs/self-hosted](https://www.semantius.com/docs/self-hosted) is
written separately and describes the current version. When you change one of
these, check the page beside it:

| Change here | Check there |
|---|---|
| `templates/.env.example`, any `${VAR}` in `templates/docker-compose.yml` | `settings.mdx` |
| `templates/variants/docker-compose-entra-idp/variant.json` | the Entra section of `settings.mdx` |
| service or container names, published ports | the override YAML in `deploy.mdx` and `variants.mdx`; the commands in `running-your-stack.mdx` and `semantius-idp.mdx` |
| loopback ports in `oauth_clients.jsonc` | `variants.mdx`; here, [`docs/discovery.md`](docs/discovery.md), [`docs/identity-provider.md`](docs/identity-provider.md) and the Entra README |
| script names, flags or messages | `quick-start.mdx`, `running-your-stack.mdx` |
| the `/.well-known/semantius.json` route | `deploy.mdx` ("Checking It Worked"), [`docs/discovery.md`](docs/discovery.md) |
| the Dokploy blueprint | `dokploy.mdx` |

The pages live in the semantius.com repository, under
`apps/web/src/content/docs/self-hosted/`.
