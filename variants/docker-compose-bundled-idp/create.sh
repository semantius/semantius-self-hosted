#!/usr/bin/env bash
# create.sh  -  create the stack FROM SCRATCH: fresh containers AND a fresh
# database. The exact inverse of destroy.sh.
#
# The stack is PostgreSQL 18 + the pg_semantius extension, fronted by PostgREST
# (HTTP + OpenAPI), a Scalar docs site, a bundled OIDC identity provider and the
# Caddy front door. It runs as its own compose project (semantius, set by `name:`
# in docker-compose.yml).
#
# WHY IT WIPES: the image's first-init scripts (CREATE EXTENSION, the authenticator
# LOGIN, anon, the optional NWIND load) run ONCE per data directory. Recreating
# containers over an existing pgdata volume silently keeps the OLD schema — so
# "create" would hand you a stale database and a test that proves nothing. A fresh
# container is not a fresh database; only dropping the volume makes it one.
#
# EVERY IMAGE COMES FROM A REGISTRY. Nothing here is built from source, so a fresh
# clone can create the stack with no toolchain installed.
#
# DESTRUCTIVE: deletes this stack's volumes. Prompts when a data volume exists;
# bypass with -y/--yes, ASSUME_YES=1 or CI=true. To KEEP your data — after a
# compose/.env/Caddyfile change — use ./up.sh instead.
#
# Usage:
#   ./create.sh                  fresh DB on the published image (what a server runs)
#   ./create.sh x.y.z-pg18       ... pinned to that tag
#   ./create.sh --no-pull        fresh DB on the locally tagged image (see up.sh)
#   ./create.sh -y               skip the confirmation prompt
set -euo pipefail
cd "$(dirname "$0")"

usage() { sed -n '/^# Usage:/,/skip the confirmation prompt/p' "$0" | sed 's/^# \{0,1\}//'; }

PULL=1; FORCE=0; DB_VERSION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --no-pull) PULL=0 ;;
    --pull)    PULL=1 ;;   # the default; accepted so it can be stated explicitly
    -y|--yes)  FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    -*)        echo "Unknown option: $1" >&2; echo >&2; usage >&2; exit 1 ;;
    *)         DB_VERSION="$1" ;;   # a bare argument is the image tag
  esac
  shift
done

if [ "$PULL" = 0 ] && [ -n "$DB_VERSION" ]; then
  echo "A version tag ('$DB_VERSION') applies only when pulling — --no-pull runs whatever is tagged locally." >&2
  exit 1
fi

# CONFIGURATION IS NOT THIS SCRIPT'S JOB. It runs docker; ./setup-env.sh writes
# .env. Creating one here would mean a command called "create the containers"
# quietly deciding your passwords — and, in a variant configured against an
# external identity provider or database, producing a file that still lacks
# every value that matters.
if [ ! -f .env ]; then
  echo "No .env in $(pwd)." >&2
  echo >&2
  echo "  ./setup-env.sh    creates it from .env.example, with generated secrets" >&2
  echo >&2
  echo "Then fill in anything the README marks as required, and run this again." >&2
  exit 1
fi

# Values this stack cannot start without are written `${VAR:?...}` in the compose
# file, so they can be read straight out of it — no list to keep in step. Without
# this, a missing value surfaces as a wall of compose interpolation errors.
missing=""
for var in $(grep -oE '\$\{[A-Z_][A-Z0-9_]*:\?' docker-compose.yml | sed 's/^\${//; s/:?$//' | sort -u); do
  value="$(grep -E "^${var}=" .env | tail -1 | cut -d= -f2- | tr -d '')"
  if [ -z "$value" ]; then missing="$missing $var"; fi
done
if [ -n "$missing" ]; then
  echo "This stack needs values in .env before it can start:" >&2
  for var in $missing; do echo "  $var" >&2; done
  echo >&2
  echo "See README.md in this folder." >&2
  exit 1
fi

# Only prompt when there is actually data to lose. The compose project name is
# parsed from `name:` in docker-compose.yml so it stays a single source of truth,
# and the volumes are found by the label compose stamps on them.
PROJECT="$(sed -nE 's/^name:[[:space:]]*([^[:space:]#]+).*/\1/p' docker-compose.yml | head -1)"
VOLUMES="$(docker volume ls -q --filter "label=com.docker.compose.project=${PROJECT}" 2>/dev/null || true)"

if [ -n "$VOLUMES" ]; then
  if [ "$FORCE" != 1 ] && [ "${ASSUME_YES:-}" != "1" ] && [ "${CI:-}" != "true" ]; then
    echo "An existing database volume was found for '${PROJECT}':"
    echo "$VOLUMES" | sed 's/^/  /'
    # No terminal (a script, CI, an agent): there is nobody to answer, so refuse
    # instead of failing on EOF or hanging on an open pipe.
    if [ ! -t 0 ]; then
      echo "Not asking without a terminal. Pass -y (or ASSUME_YES=1) to delete it," >&2
      echo "or run ./up.sh to keep the data." >&2
      exit 1
    fi
    read -r -p "create DELETES it (all data) and starts from scratch. Continue? [y/N] " ans
    case "$ans" in y|Y) ;; *) echo "Cancelled. (./up.sh recreates the containers and KEEPS the data.)"; exit 1 ;; esac
  fi
  echo "== Wiping the stack + its volumes (down -v) =="
else
  echo "== No existing volumes — creating the stack from scratch =="
fi
# --remove-orphans as well: a bare `down` only removes containers for services
# CURRENTLY in the compose file, so one left behind by a RENAMED service (the SPA
# was `web` before it became `nginx`) survives the wipe — and then collides with
# the new service over its `container_name:`, failing the next up with
# "Conflict. The container name /semantius-app is already in use". up.sh passes
# the same flag, but that one is too late: compose drops orphans AFTER creating
# the service containers, i.e. after the conflict has already fired.
docker compose down -v --remove-orphans

# Everything past the wipe is exactly `up`, so it lives in one place.
UP_ARGS=""
if [ "$PULL" = 0 ]; then UP_ARGS="--no-pull"; fi
if [ -n "$DB_VERSION" ]; then UP_ARGS="$UP_ARGS $DB_VERSION"; fi
# shellcheck disable=SC2086
exec ./up.sh $UP_ARGS
