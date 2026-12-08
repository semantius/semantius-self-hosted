# Semantius on Dokploy: `dokploy-semantius-idp`

A [Dokploy](https://dokploy.com) blueprint of the complete stack, the bundled
identity provider included. Nothing here is run directly: Dokploy deploys it.
The target server needs **docker compose ≥ 2.23.1** (inline `configs.content`).

| File | What it is |
|---|---|
| `docker-compose.yml` | the stack, with no published ports, and the Caddyfile and idp config embedded |
| `template.toml` | Dokploy's variables (`${domain}`, generated secrets) and the env written to the deployment |
| `meta.json` | the gallery card |
| `import.base64.txt` | the compose **and** `template.toml` as one string, for Dokploy's Import box |

## Deploy

In Dokploy: **Create Service → Advanced → Import**, then paste the contents of
`import.base64.txt`. Dokploy shows the resolved compose, env, mounts and domains
before you deploy, and generates the three secrets.

**Then open the deployment right away and complete the setup page.** The
deployment is public, and until an account exists, whoever completes that
page becomes the administrator.

The generated env:
- wires the bundled issuer to the deployment
  (`IDP_BASE_URL=https://${main_domain}/idp`);
- turns on the per-request issuer (`IDP_DYNAMIC_ISSUER=true`, safe behind
  Dokploy's Traefik);
- templates the web app's redirect URIs on the request host
  (`PUBLIC_WEB_ORIGIN=https://{host}`).

So a domain attached **after** deploy works for sign-in, the app and the API.
Two values stay on the deploy-time domain, so update them in the
**Environment** tab once you attach your real one:
- `IDP_BASE_URL`, the base of every e-mail link;
- `PUBLIC_API_URL`, the host the API docs' "Test Request" calls.

The blueprint also loads the Northwind demo (`NWIND=TRUE`). Delete that line
before the first deploy if you want an empty database.

## Raw or Git source instead of Import

`template.toml` only runs on the template paths. With a **Raw** or **Git**
compose source, Dokploy reads just the compose file, so you fill the
**Environment** tab yourself:
- `POSTGRES_PASSWORD`, `SEMANTIUS_AUTHENTICATOR_PASSWORD` (`openssl rand -hex 24`
  for each) and `IDP_SECRET` (`openssl rand -base64 48`). Without them the
  deploy fails at interpolation.
- The rest of `template.toml`'s env block: `IDP_BASE_URL`, `PUBLIC_WEB_ORIGIN`,
  `IDP_DYNAMIC_ISSUER`, `TRUSTED_PROXIES`, `PUBLIC_API_URL`. Without them the
  issuer, the web app's redirect address and the API docs point at
  `localhost`, so sign-in breaks on a real domain.

## After the first deploy

- **Redeploying does not re-pull the database image.** Dokploy deploys with
  `docker compose up -d --build --remove-orphans`, not with `up.sh`, so the
  script's explicit DB pull never runs. The services with `pull_policy: always`
  are still re-pulled on every redeploy; `postgres` has no pull policy, so
  compose pulls it only when the server has no copy, and the deployment keeps
  the DB image of its **first** deploy. To move it, pin `SEMANTIUS_DB_VERSION`,
  or turn on **Pull latest images on deploy** in the compose service's
  **Advanced** settings (it adds `--pull always`; off by default) and redeploy.
  A newer DB image swaps the binaries only: the schema in the existing volume
  stays as it was until the update in
  [Upgrades](../../docs/operations.md#upgrades).
- **Deleting the deployment deletes its database volume.** Take a backup first.
  Dokploy names the containers, so on the server find the database's name with
  `docker ps --format '{{.Names}}' | grep postgres`, then run
  `docker exec <name> pg_dump -U postgres -Fc -d semantius > semantius.dump`.
  Keep the deployment's `IDP_SECRET` with the dump
  ([Back up and restore](../../docs/operations.md#back-up-and-restore)).

The Dokploy guide on semantius.com covers the same steps:
[One-Click Deploy with Dokploy](https://www.semantius.com/docs/self-hosted/dokploy).
How this folder is generated is in [CONTRIBUTING.md](../../CONTRIBUTING.md#the-dokploy-blueprint).
