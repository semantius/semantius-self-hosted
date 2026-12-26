# Semantius, complete: `docker-compose-bundled-idp`

The whole stack, including its own identity provider: PostgreSQL with
pg_semantius, the HTTP API and its docs, the web app, and semantius-idp, all
behind one front door on port 3000. This folder is runnable as it stands.

## Start

```bash
./setup-env.sh     # writes .env with generated secrets (Windows: setup-env.cmd)
./create.sh        # pulls the images, creates the database, starts everything (create.cmd)
```

`create` refuses to run without a `.env`. A first run takes more than a minute
while the database sets itself up. Then open **http://localhost:3000/**: until
an account exists, sign-in shows the setup page, and whoever completes it
becomes the administrator. Do that straight away.

| URL | What |
|---|---|
| http://localhost:3000/ | the web app |
| http://localhost:3000/api-docs/ | the API docs |
| http://localhost:3000/rest/ | the API (`/gateway/rest/` accepts an API key) |
| http://localhost:3000/idp/ | the identity provider (account, admin, API keys) |

**The values the scripts ask for.**
- `.env` must hold `IDP_SECRET`, `POSTGRES_PASSWORD` and
  `SEMANTIUS_AUTHENTICATOR_PASSWORD`.
- `./setup-env.sh` generates all three, and fills in any that are missing or
  still the `.env.example` value. Every other value in the file is left alone.
- What each one protects is in `.env.example`.

**Every day:**
- `./up.sh` applies a change to `.env` and **keeps** the data.
- `./create.sh` and `./destroy.sh` **delete** it.
- `./status.sh`, `./stop.sh` and `./start.sh` show, stop and start the stack.

## For agents setting this up for someone

The addresses below use port 3000, the default of `WEB_PORT` in `.env`.

1. **Before you start**, check two things:
   - `docker compose version` works;
   - ports 3000, 5434 and 6432 are free.

   If `docker volume ls --filter label=com.docker.compose.project=semantius`
   lists anything, a Semantius database already exists on this machine. Ask the
   user before going further.
2. **Run `./setup-env.sh`, then `./create.sh`**, in the background or with a
   timeout of about ten minutes. Exit status 0 means the database and the
   identity provider are healthy.
   - Do not pass `-y`, and make sure neither `CI=true` nor `ASSUME_YES=1` is
     set in your shell: each skips the prompt too. A first install never
     prompts, and a prompt means there is data to delete.
   - Do not read `.env`; it holds the secrets.
3. **Ready when** both of these succeed:
   - `curl -fsS http://localhost:3000/idp/readyz`
   - `curl -fsS -o /dev/null http://localhost:3000/rest/`
4. **Hand over to the user.** They open http://localhost:3000/ and create the
   administrator. That account is theirs, so they choose its password; do not
   create it for them. You can tell they are done when
   `curl -s -o /dev/null -w '%{http_code}' http://localhost:3000/idp/setup`
   stops answering `200`.
5. **Connect the `semantius` CLI.** Follow "Setting up through an AI agent" in
   the [CLI's README](https://github.com/semantius/semantius-cli#setting-up-through-an-ai-agent).
   Run `semantius use localhost:3000 --login-flow device` in the background,
   give the user the link and code it prints, then run `semantius whoami`.
6. **Ask first** before changing `.env` (ports, `NWIND` sample data) and
   before running `create -y` or `destroy`.

## More

- [README](../../README.md): what Semantius is, and the other variants.
- [docs/operations.md](../../docs/operations.md): going live, backups,
  upgrades, troubleshooting.
- [Self-hosting guides](https://www.semantius.com/docs/self-hosted) on
  semantius.com.
