#!/usr/bin/env bash
set -Eeuo pipefail

TAG="${1:?Usage: deploy.sh <full-40-character-commit-SHA>}"
[[ "$TAG" =~ ^[0-9a-f]{40}$ ]] || { echo 'ERROR: expected full 40-character git SHA' >&2; exit 2; }
BASE=/home/alptrack-deploy/alptrack-staging
COMPOSE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/compose.yaml"
SMOKE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/smoke.py"
CURRENT="$BASE/current.env"
[[ -f "$BASE/app.env" && -f "$BASE/db.env" ]] || { echo 'ERROR: create staging secrets first' >&2; exit 1; }

# Same lock for all deployments, including manual rollback.
exec 9>"$BASE/deploy.lock"
flock -w 30 9 || { echo 'ERROR: another deployment is running' >&2; exit 1; }

IMAGE="${LAB6_REGISTRY:-ghcr.io}/shaddy-git/alp_track:$TAG"
old_tag=''
if [[ -f "$CURRENT" ]]; then
  old_tag=$(sed -n 's/^ALPTRACK_RELEASE=//p' "$CURRENT")
  [[ "$old_tag" =~ ^[0-9a-f]{40}$ ]] || { echo 'ERROR: invalid previous release state' >&2; exit 1; }
fi

compose() { docker compose -f "$COMPOSE" "$@"; }

# Download before changing any running container.
echo "[1/5] Pull $IMAGE"
docker pull "$IMAGE"

CANDIDATE=$(mktemp "$BASE/candidate.XXXXXX")
chmod 600 "$CANDIDATE"
trap 'rm -f "$CANDIDATE"' EXIT
printf 'ALPTRACK_IMAGE=%s\nALPTRACK_RELEASE=%s\n' "$IMAGE" "$TAG" > "$CANDIDATE"

rollback() {
  echo 'RELEASE FAILED - trying to restore previous version' >&2
  if [[ -n "$old_tag" ]]; then
    if ! compose --env-file "$CURRENT" up -d --no-build --no-deps app; then
      echo 'CRITICAL: rollback start failed; inspect Docker logs' >&2
      return 1
    fi
    if ! python3 "$SMOKE" "$old_tag"; then
      echo 'CRITICAL: old release smoke check failed; inspect manually' >&2
      return 1
    fi
    echo "RESTORED $old_tag" >&2
  else
    compose --env-file "$CANDIDATE" stop app || true
    echo 'No previous release yet; failed first deployment was stopped' >&2
  fi
}

# Existing version is not stopped until after the new image is downloaded.
echo '[2/5] Start isolated staging PostgreSQL'
if ! compose --env-file "$CANDIDATE" up -d --wait db; then
  rollback || true
  exit 1
fi

echo '[3/5] Apply staged database migrations'
if ! compose --env-file "$CANDIDATE" run --rm --no-deps --workdir /app app \
   python -m flask --app manage.py db upgrade; then
  rollback || true
  exit 1
fi

echo '[4/5] Switch staging application container'
if ! compose --env-file "$CANDIDATE" up -d --no-build --no-deps app; then
  rollback || true
  exit 1
fi

echo '[5/5] Validate live release (health, version, auth, mountains)'
if ! python3 "$SMOKE" "$TAG"; then
  rollback || true
  exit 1
fi

# Accept the release only after all checks pass.
mv -f "$CANDIDATE" "$CURRENT"
trap - EXIT
echo "RELEASE ACCEPTED $TAG"
