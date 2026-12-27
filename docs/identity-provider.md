# The `idp` service — the bundled identity provider

[semantius-idp](https://github.com/semantius/semantius-idp) is a full OIDC/OAuth
authorization server, and in this stack it is the **default issuer**. It shares
`postgres` (its own `idp` schema, migrated on boot), holds the users, the OAuth
clients and the signing keys, and needs no volume of its own.

## Mounted at `/idp`, discoverable at the origin root

Caddy proxies `/idp/*` **without stripping the prefix** (`handle`, not
`handle_path`). The prefix is part of the issuer: `server.baseUrl` carries it and
the idp renders every link, cookie `Path`, e-mail URL and redirect from that one
value. Strip it and sign-in *appears* to work while the session cookie is set on a
path the browser never sends back.

The metadata is the mirror-image problem. A client handed the issuer
`<origin>/idp` does **not** fetch `{issuer}/.well-known/...` — RFC 8414 §3.1 puts
the well-known segment *between* the host and the path. So the Caddyfile routes
all of these to the idp:

| Path | Why |
|---|---|
| `/.well-known/openid-configuration` | the root form, used by this stack's own SPA |
| `/.well-known/oauth-authorization-server` | ditto, RFC 8414 spelling |
| `/.well-known/jwks.json` | the signing keys |
| `/.well-known/oauth-authorization-server/idp` | the **RFC 8414 suffix form** a strict client asks for |
| `/.well-known/openid-configuration/idp` | the OIDC-discovery spelling of the same |

Those paths live at the origin root, which otherwise belongs to the SPA, so they
have to be routed explicitly. Nothing does it for you, and the symptom is a client
that cannot discover an idp which is working perfectly.

## Configuration

Two commented JSONC files in [`semantius-idp-config/`](../templates/semantius-idp-config/), bind-mounted
**read-only** — the container never writes its own configuration:

| File | Holds |
|---|---|
| [`config.jsonc`](../templates/semantius-idp-config/config.jsonc) | the issuer, the database (pooled + direct), the token shaping, sign-up policy, branding |
| [`oauth_clients.jsonc`](../templates/semantius-idp-config/oauth_clients.jsonc) | the OAuth clients — the source of truth, reconciled into the database at every start |

They accept `${env:NAME}` / `${env:NAME:-default}` placeholders, resolved from the
`idp` service's environment. Configuration is read **once, at start-up**: edit,
then `docker compose restart idp`. There is no hot reload and `SIGHUP` is ignored.

Four settings there are load-bearing and worth knowing:

- **`database.ssl: "disable"`** — the idp defaults `ssl` to `require` for any
  non-localhost host, and the bundled Postgres speaks plain TCP inside the compose
  network. Without this it cannot connect at all.
- **`jwt.claims: { "role": "authenticated" }`** — the static claim PostgREST maps to
  a database role. A *static* claim, so it belongs here and not in a `roles.jsonc`
  (that file is the per-user catalog, emitted as the `roles` array).
- **`server.trustProxy: true`** — the idp always sits behind this stack's Caddy,
  which sets `X-Forwarded-*` by default.
  The other half is `TRUSTED_PROXIES`, read by the [`Caddyfile`](../templates/Caddyfile)'s
  global `trusted_proxies` block: the CIDRs whose forwarded headers Caddy
  believes. Unset means loopback only, which is nobody — right when Caddy is
  the edge. The Dokploy template sets `172.16.0.0/12` (Docker's address pools)
  so that Traefik, which sits in front there, is trusted and the real client
  address reaches the idp; without it every user shared one rate-limit bucket
  and the audit trail named the proxy. Trust is exactly as wide as that list —
  a trusted caller can forge the client address — so tighten it to
  `dokploy-network`'s subnet (`docker network inspect dokploy-network`) once
  you know it.
- **`admin.database: "read-only"`** — turns on `/idp/admin/database`, a schema
  explorer and SQL console over this stack's Postgres (the whole cluster, not just
  the `idp` schema — this stack exposes no `psql`). Every statement runs in a
  READ ONLY transaction, one per run, 10 s timeout, 500 rows, each execution
  audited as `database.queried`. The idp's own default is `disabled`, so this is a
  deliberate departure: an administrator who can run SQL reads every row at rest,
  password hashes and session tokens included. Set it back to `"disabled"` if your
  administrators are not trusted with that; `"read-write"` adds a mode toggle that
  commits.

`server.allowInsecureHttp` is *not* needed for `http://localhost:3000/idp` —
localhost is exempt from the https requirement. Turn it on only to reach a dev
stack over a LAN IP (`http://192.168.x.x:3000/idp`), never on a real deployment.

## Serving more than one domain (`IDP_DYNAMIC_ISSUER`)

By default the issuer is **one URL**: `IDP_BASE_URL`, fixed at boot, whatever
host a request arrives on. `IDP_DYNAMIC_ISSUER=true` makes the idp derive the
issuer **per request** from the host the request arrived on — discovery,
sign-in, authorize, token, the SPA's redirect URIs (via the
`PUBLIC_WEB_ORIGIN=https://{host}` template) and the API all follow every domain
your edge routes, with no restart and no config edit. This is what lets a
Dokploy deployment take a domain attached *after* deploy and just work.

**What deliberately does not follow the request host: e-mail links.** Password
reset and verification links are built from `IDP_BASE_URL` at boot — that is the
property that keeps a forged `Host` header out of a password-reset link. After
attaching a domain, update `IDP_BASE_URL` once for the e-mails.

Turning it on is **your assertion** that all four of these hold for every path
a request can take to the idp:

1. every hop in front of the idp **overwrites** `X-Forwarded-Host` with the
   host it matched;
2. the edge forwards only Hosts matching a configured router;
3. the edge serves a **closed set** of Host values;
4. nothing reaches the container bypassing that edge.

Condition (1) is the one that gets stated wrongly, and it is *not* "a proxy
validates `Host`": the idp reads `X-Forwarded-Host` first, and nginx, an AWS ALB
and a GCP load balancer all **pass an inbound `X-Forwarded-Host` through
untouched** unless configured. For nginx the required line is literally:

```nginx
proxy_set_header X-Forwarded-Host $host;
```

Dokploy's Traefik satisfies all four conditions, and the generated blueprint
sets `IDP_DYNAMIC_ISSUER=true`. A **bare-`SITE_ADDRESS` Caddy deployment does
not** — Caddy configured with one `SITE_ADDRESS=<domain>` still answers *every*
Host pointed at the server, failing condition (3) — so leave the flag off there.

Two more consequences worth knowing, both by design:

- **Sessions and tokens are host-scoped.** The session cookie is host-only, so
  each domain signs in separately; access tokens carry the issuing host as
  `iss` and outstanding ones stop verifying on other hosts for up to their
  15-minute TTL after you switch domains.
- **Social login callbacks stay canonical.** Providers register one callback
  URL, built from `IDP_BASE_URL` — social sign-in works on the canonical host
  only, and the idp logs a boot warning about it when both are enabled.

## Adding an OAuth client

Add an entry to [`oauth_clients.jsonc`](../templates/semantius-idp-config/oauth_clients.jsonc) and
`docker compose restart idp`. In a variant folder that file is generated, so add
the entry to your own copy, mounted as
[Customising the idp config](operations.md#customising-the-idp-config) shows.
At start-up the file is reconciled into the database under an advisory lock: new clients are inserted, changed ones updated, and a
client **no longer listed is disabled** and its tokens revoked (deleted instead,
if you set `oauth.reconcile.prune`). Dynamic client registration is off and the
client CRUD endpoints are unreachable, so this file is the only way in.

Redirect URIs are **exact matches, no wildcards**. The shipped SPA entry builds
its one URI as `${PUBLIC_WEB_ORIGIN}/oauth2_callback`, which is what the web app
actually requests (`${window.location.origin}/oauth2_callback`). A mismatch shows
up as an error page on the idp naming the offending URI.

Two clients ship in the file: `public-client` (the web app above) and
`semantius-cli` — `type: "native"`, public, PKCE, catching its code on
`http://127.0.0.1:{53682,53683,53684,18682,28682}/callback`. Loopback IPs get RFC 8252 §7.3's
port carve-out, so a CLI binding any other 127.0.0.1 port still matches;
`localhost` does not, and is compared whole.

## Minting a token without a browser

For scripted access to the bundled issuer, use a per-user **API key** — the
supported path (there is no `client_credentials` grant):

1. sign in and create a key at `/idp/account/api-keys`;
2. send the key straight at the **gateway**, which performs the exchange itself
   and injects the bearer token:

```bash
curl -s -H "x-api-key: idp_…" "http://localhost:3000/gateway/rest/_settings?limit=1"
```

   Or do the exchange yourself and call the direct `/rest` route — which is
   exactly what the gateway does on your behalf:

```bash
JWT=$(curl -s -H "x-api-key: idp_…" http://localhost:3000/idp/api/auth/token \
      | sed 's/.*"token":"//; s/".*//')
curl -s -H "Authorization: Bearer $JWT" "http://localhost:3000/rest/_settings?limit=1"
```

The exchanged token carries the same `"role": "authenticated"` claim, so PostgREST
treats it exactly like a browser token.

## Using a different issuer

The idp is the default, not a requirement. To point the stack at your own IdP,
set in `.env`:

- `VITE_OAUTH_CONFIG` — its discovery URL;
- `VITE_OAUTH_CLIENT_ID` — a public client registered there, whose redirect URI is
  `<your front door>/oauth2_callback`;
- `VITE_OAUTH_AUDIENCE` — the API audience it expects (its issuer URL, if it has
  no separate one);
- `JWKS_URL=` — **empty**, so `jwks-fetch` derives the keys from that discovery
  document;
- `SEMANTIUS_IDP_TYPE=custom` and `CLI_OAUTH_CLIENT_ID` — what the stack
  *publishes about itself* at
  [`/.well-known/semantius.json`](discovery.md).
  Nothing derives either one, so left alone the document keeps announcing the
  bundled idp: `semantius`, and a `semantius-cli` client id that does not exist
  at your issuer. Register a public client there whose redirect URIs are
  `http://127.0.0.1:53682/callback`, `:53683`, `:53684`, `:18682` and
  `:28682`, and name it here.

Note that this only re-points the **bundled** stack, which keeps running its idp
beside the issuer you just configured — two identity systems on one front door,
and the SPA's account links still lead to the idp's. Use
[`variants/docker-compose-entra-idp/`](#the-entra-id-variant)
instead: same stack, generated without the idp.

### The Entra ID variant

The same stack with the `idp` service, its routes, its config and its variables
removed, and Microsoft Entra ID signing the tokens instead. It **cannot start
unconfigured**: the tenant's discovery URL, the SPA's client id, the scope and
audience its tokens are minted for, and the audience this stack requires are all
`required` variables.

Everything else Entra needs is already in the generated compose, because it is
identical for every tenant: the `$.roles[0]` claim key (Entra cannot emit a claim
called `role` — both `role` and `roles` are in its restricted set), the empty
`JWKS_URL` that derives the keys from discovery, the docs on `/rest`, and an
account menu pointing at Microsoft's My Account. Your `.env` carries only your
tenant and app ids.

**Microsoft Entra ID** is worked end to end — registrations, claims, the exact
`.env`, and the errors you will hit — in
[`variants/docker-compose-entra-idp/README.md`](../variants/docker-compose-entra-idp/README.md),
with a PowerShell script that creates the three app registrations and writes the
`.env` for you.

### Another issuer — Okta, Keycloak, Auth0

Copy `templates/variants/docker-compose-entra-idp/variant.json`, change the defaults
that are Entra-specific — `SEMANTIUS_IDP_TYPE` among them, to `custom` — and
you have a variant for it. Most issuers are *easier*: they can emit a literal `"role": "authenticated"` claim, so the claim key stays at
its default, and their userinfo endpoint accepts their own access tokens.

### What your issuer has to do

- Mint an access token whose role claim says `authenticated` — either
  `"role": "authenticated"` (what the bundled idp does) or an `authenticated`
  entry in a `roles` array, with `PGRST_JWT_ROLE_CLAIM_KEY=$.roles[0]`. Without
  it PostgREST falls back to `anon` and every data request is *permission
  denied*.
- Carry a stable `sub`. The user row is created from it on first sign-in, by
  `get_userinfo`; `email`, `name`, `given_name` and `family_name` fill in the
  rest of the record when present. On a fresh database the first user to sign in
  becomes the administrator.
- **Pin the audience** if your issuer's signing keys are shared between tenants
  (Entra ID's are): nothing here validates `iss`, so `PGRST_JWT_AUD` — and
  `_settings.jwt_aud` for direct SQL callers — is what ties a token to *your*
  registration rather than to anyone else's on the same issuer.

### What is gone without the idp

Gone with the idp: the `/idp/*` and `/gateway/*` routes, the
API-key exchange, and the docs' credential-free "Test Request" (paste a bearer
token into Scalar's Authentication box instead). The docs default to `/rest`
here rather than `/gateway/rest`.
