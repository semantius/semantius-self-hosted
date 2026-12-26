# Operating the stack

Going live, backups, upgrades, secrets, key rotation and troubleshooting. Every
command runs from your variant folder (`variants/docker-compose-bundled-idp/` unless
you chose another), where `docker compose` finds the stack on its own. The
database is `semantius`, `POSTGRES_DB`'s default. How the pieces fit together
is in [architecture.md](architecture.md).

The site's [self-hosting guides](https://www.semantius.com/docs/self-hosted)
cover the same ground for the current version, with more explanation. Where
they differ from the files in your checkout, the files win.

## Going live

On a server with a domain pointing at it:

1. **Settings in `.env`:**
   - `SITE_ADDRESS=yourdomain.com`: Caddy then obtains and renews a certificate
     on its own;
   - `IDP_BASE_URL=https://yourdomain.com/idp`;
   - `PUBLIC_WEB_ORIGIN=https://yourdomain.com`;
   - `PUBLIC_API_URL=https://yourdomain.com/gateway/rest`
     (`…/rest` in `docker-compose-entra-idp`).
2. **Secrets.** `./setup-env.sh` replaces any secret that is still the
   `.env.example` value. Never copy a `.env` from your laptop.
3. **Sample data.** `NWIND=TRUE` loads the Northwind demo on first creation.
   Remove the line before the first `./create.sh` for an empty database.
4. **Email.** Set `RESEND_API_KEY`, **and** a real sender in `email.from`. The
   shipped `idp@example.com` is in `config.jsonc`, so that means your own copy
   ([Customising the idp config](#customising-the-idp-config)).
5. **Versions.** Pin them ([Upgrades](#upgrades)).
6. **Ports**, in a `docker-compose.override.yml` beside `docker-compose.yml`.
   Compose reads it automatically, and `git pull` leaves it alone:

   ```yaml
   services:
     semantius:
       ports: !override
         - "80:80"
         - "443:443"
     postgres:
       ports: !override
         - "127.0.0.1:${POSTGRES_PORT:-5434}:5432"
     pgbouncer:
       ports: !override
         - "127.0.0.1:${PGBOUNCER_PORT:-6432}:5432"
   ```

   - `!override` replaces a list instead of adding to it, and needs Docker
     Compose 2.24.4 or newer. Without it, ports 3000, 5434 and 6432 stay
     published.
   - Port 80 is required: the certificate authority checks the domain on it.
   - The database ports are bound to the server itself because a published port
     is otherwise open on every interface, and **ports Docker publishes bypass
     `ufw`**. 5434 accepts the `postgres` superuser.

   If machines other than the server need SQL access, bind the ports to the
   interface those machines reach instead of `127.0.0.1`, and limit who can
   connect in your provider's firewall, since `ufw` does not apply.

Then run `./create.sh` the first time, or `./up.sh` on an existing stack. Check
with `curl -fsS https://yourdomain.com/.well-known/semantius.json`. **Open the
site straight away and complete the setup page.** Until someone does, whoever
opens it first becomes the administrator.

## Back up and restore

The data, the identity provider's users and its signing keys all live in one
database:

```bash
docker compose exec -T postgres pg_dump -U postgres -Fc -d semantius > semantius.dump
```

- `-T` keeps a terminal from corrupting the binary dump.
- `postgres` is used because it bypasses row-level security; an ordinary
  account would dump only the rows it may see.
- **Keep the `.env` with the dumps.** The idp's signing keys are stored
  encrypted with `IDP_SECRET`, and a restore without the same secret cannot
  decrypt them.
- **`./create.sh` and `./destroy.sh` delete every volume**: the database, the
  fetched keys and Caddy's certificates. Dump before running either.

**Restore. Untested on this stack: try it on a throwaway copy first.** The
rules come from [pg_semantius: back up](https://www.semantius.com/docs/pg-semantius/maintain#back-up):
- restore into an empty database, as `postgres`;
- then apply the two `ALTER DATABASE` settings;
- the extension files must be the same version or newer.

```bash
docker compose stop idp postgrest pgbouncer     # nothing may hold a connection
docker compose exec -T postgres dropdb -U postgres semantius
docker compose exec -T postgres createdb -U postgres -T template0 -E UTF8 semantius
docker compose exec -T postgres pg_restore -U postgres -d semantius < semantius.dump
docker compose exec -T postgres psql -U postgres -d semantius \
  -c "ALTER DATABASE semantius SET timezone = 'UTC';" \
  -c "ALTER DATABASE semantius SET intervalstyle = 'iso_8601';"
./up.sh
```

## Upgrades

**Pin versions** in `.env`:
- `SEMANTIUS_DB_VERSION=x.y.z-pg18`, `SEMANTIUS_APP_VERSION=x.y.z` and
  `SEMANTIUS_IDP_VERSION=x.y.z`. The tags are on the
  [GHCR package pages](https://github.com/orgs/semantius/packages).
- On `latest`, every `./up.sh` and `./create.sh` moves to whatever was
  published last.
- `./up.sh x.y.z-pg18` pins the database for one run only.
- The shipped idp config needs **semantius-idp 0.6.9 or later**; older images
  refuse to start.

**The app and the identity provider:** change the version, then `./up.sh`. The
data is kept.

**The database** takes one more step. A newer image brings newer extension
files, but the database was set up once, at creation, and keeps its schema.
Back up, change the version and run `./up.sh`, then:

```bash
docker compose exec -T postgres psql -U postgres -d semantius \
  -c "ALTER EXTENSION pg_semantius UPDATE;" \
  -c "CALL semantius.migrate();"
docker compose exec -T postgres psql -U postgres -d semantius -c "SELECT * FROM semantius.status();"
```

Both statements are safe to run again. Never use `./create.sh` to "refresh" a
database you want to keep: it deletes it.

**The stack files:** `git pull`, then `./up.sh`. Your `.env` and
`docker-compose.override.yml` are not part of the repository, so they survive.
An edit to a generated file can block the pull instead.

**On Dokploy** every deploy re-pulls the database image too, so on `latest` a
redeploy can move it; pin `SEMANTIUS_DB_VERSION` to hold it, and run the update
above after a move. See the
[Dokploy README](../variants/dokploy-bundled-idp/README.md#after-the-first-deploy).

## Changing secrets

**The two database passwords** are set inside the database when it is created,
so changing only `.env` breaks the logins. Change the database first, then
`.env`, then recreate:

```bash
NEW="$(openssl rand -hex 24)"        # hex: it goes into connection URLs
docker compose exec -T postgres psql -U postgres -c "ALTER ROLE semantius_authenticator PASSWORD '$NEW';"
# set SEMANTIUS_AUTHENTICATOR_PASSWORD=$NEW in .env, then:
./up.sh
```

`POSTGRES_PASSWORD` works the same way, with `ALTER ROLE postgres`.

**`IDP_SECRET` is not routine.** It encrypts the stored signing keys, so a new
one signs everyone out and leaves no key to sign with until a fresh one exists.
The procedure is "Rotating `secret`" in the
[semantius-idp runbooks](https://github.com/semantius/semantius-idp/blob/main/docs/runbooks.md#rotating-secret).
On this stack (`./up.sh` brings the idp back with a fresh key, and fetches it
for the API):

```bash
docker compose stop idp
docker compose exec -T postgres psql -U postgres -d semantius -c 'delete from idp.jwks'
# put the new IDP_SECRET in .env, then:
./up.sh
```

## Key rotation

PostgREST validates tokens against keys `jwks-fetch` downloads **once per
start**. When the issuer rotates its signing key, new tokens fail until you run
`./jwks-refresh.sh` (`jwks-refresh.cmd`). It re-fetches the keys and restarts
only the API; [architecture.md](architecture.md#the-jwks-fetch-service--why-it-exists)
explains why it restarts rather than reloads.

- **The bundled idp rotates every 90 days** (`jwt.rotationInterval` in
  `config.jsonc`). It publishes the new key **one hour** before it signs with it,
  and keeps the retired key published for a grace period.
- **An external issuer** (Entra ID and others) rotates on its own timetable.

A refresh inside that hour means no failed call at all. For the bundled idp,
schedule it every 30 minutes (each run restarts the API for about a second), or
run it when API calls start failing:

```cron
*/30 * * * *  cd /path/to/semantius-self-hosted/variants/docker-compose-bundled-idp && ./jwks-refresh.sh >> /var/log/jwks-refresh.log 2>&1
```

For an external issuer, a daily run (`0 3 * * *`) is the safe default, as the
Entra README says.

To rotate the bundled idp's key now:

```bash
docker compose exec idp idp rotate-keys
./jwks-refresh.sh
```

## Customising the idp config

`semantius-idp-config/` in a variant folder is generated: a rebuild overwrites
it, and an edit there blocks `git pull`. Change a copy instead, and mount the
copy:

```bash
cp -r semantius-idp-config my-idp-config
```

```yaml
# docker-compose.override.yml
services:
  idp:
    volumes: !override
      - ./my-idp-config:/config:ro
```

- Run `./up.sh` once, so the mount takes effect.
- After that, `docker compose restart idp` applies each edit. The files are read
  once, at start-up.
- Your copy does not receive later changes to the shipped one, so compare the
  two after a `git pull`.

The Caddyfile works the same way. `semantius` mounts three things, and
`!override` replaces the whole list, so list all three:

```yaml
services:
  semantius:
    volumes: !override
      - ./my-Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
```

## One stack per Docker host

Every variant runs as compose project `semantius`, with the same container
names (`semantius-postgres`, …) and the same host ports. Two variant folders on
one Docker host are therefore the same stack:
- `./create.sh` or `./destroy.sh` in one deletes the other's database;
- `./up.sh` in one takes the other over.

Run one per host.

## Troubleshooting

- **`./status.sh`.** `postgres`, `idp` and `nginx` report `(healthy)`. The
  others have no healthcheck and show `Up`. `jwks-fetch` is a one-shot and
  shows `Exited (0)`, which is normal.
- **Is it ready?** Two checks:
  - `curl -fsS http://localhost:3000/idp/readyz`
  - `curl -fsS -o /dev/null http://localhost:3000/rest/`

  The first start takes more than a minute while the database sets itself up.
- **Logs:** `docker compose logs <service>`, for example
  `docker compose logs idp`.
- **A port is taken:** change `WEB_PORT`, `POSTGRES_PORT` or `PGBOUNCER_PORT` in
  `.env`, then run `./up.sh`.
- **Signed in, but every API call is rejected:** the issuer rotated its keys.
  Run `./jwks-refresh.sh`.
- **`/.well-known/semantius.json` answers with empty fields** after an upgrade:
  run `./up.sh`, not a restart ([discovery.md](discovery.md)).
- **The database looks like the old version** after an image update: see
  [Upgrades](#upgrades).
- **No administrator can sign in:** follow "Promoting a user when nobody can
  sign in" in the
  [semantius-idp runbooks](https://github.com/semantius/semantius-idp/blob/main/docs/runbooks.md#promoting-a-user-when-nobody-can-sign-in),
  running its SQL with `docker compose exec -T postgres psql -U postgres -d semantius -c "…"`.
