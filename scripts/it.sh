#!/usr/bin/env bash
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
root="$(cd "$(dirname "$0")/.." && pwd)"

# Round 29 D (D375): `--aurral3` runs AurralLibraryIT against Aurral 3 in the dev stack's `aurral3` container, on an
# internal Docker network (no route to the internet or any real server), reached through 127.0.0.1:4535. Nothing is
# pulled: the image must already be here, pinned by digest (MAGPIE_AURRAL3_IMAGE=ghcr.io/lklynet/aurral@sha256:…),
# and dev/.env.local must hold the dev Aurral account (AURRAL3_ADMIN_USER, AURRAL3_ADMIN_PASSWORD). When any of that is
# missing, or Aurral 3 doesn't answer offline, it prints why and skips (exit 0), as the plan allows.
if [ "${1:-}" = "--aurral3" ]; then
  skip() { echo "SKIP scripts/it.sh --aurral3: $*" >&2; exit 0; }
  image="${MAGPIE_AURRAL3_IMAGE:-}"
  case "$image" in
    *@sha256:*) ;;
    *) skip "MAGPIE_AURRAL3_IMAGE isn't an image pinned by digest (…@sha256:…)" ;;
  esac
  docker image inspect "$image" >/dev/null 2>&1 ||
    skip "the Aurral 3 image isn't on this machine, and it is never pulled here"
  docker image inspect node:22-alpine >/dev/null 2>&1 || skip "node:22-alpine (the relay) isn't on this machine"
  env_file="$root/dev/.env.local"
  { [ -f "$env_file" ] && grep -q 'Magpie dev stack' "$env_file" && grep -q '^AURRAL3_ADMIN_USER=' "$env_file" &&
    grep -q '^AURRAL3_ADMIN_PASSWORD=' "$env_file"; } ||
    skip "dev/.env.local has no dev Aurral account (AURRAL3_ADMIN_USER, AURRAL3_ADMIN_PASSWORD)"
  user="$(grep '^AURRAL3_ADMIN_USER=' "$env_file" | head -1 | cut -d= -f2-)"
  password="$(grep '^AURRAL3_ADMIN_PASSWORD=' "$env_file" | head -1 | cut -d= -f2-)"
  MAGPIE_AURRAL3_IMAGE="$image" docker compose -f "$root/dev/docker-compose.yml" --profile aurral3 up -d aurral3 aurral3-door >/dev/null ||
    skip "the aurral3 container didn't start"
  url="http://127.0.0.1:4535"
  up=0
  for _ in $(seq 1 120); do
    if curl -fsS --max-time 2 "$url/api/health" >/dev/null 2>&1; then up=1; break; fi
    sleep 1
  done
  [ "$up" = 1 ] || skip "Aurral 3 didn't answer on its internal network within 120 s (it may need the internet to start)"
  # One sign-in, so Aurral saves the Subsonic password `/rest` checks tokens against (plan §2.2, routes/auth.ts:112).
  body="$(python3 -c 'import json,sys; print(json.dumps({"username": sys.argv[1], "password": sys.argv[2]}))' "$user" "$password")"
  curl -fsS --max-time 10 -o /dev/null -H 'Content-Type: application/json' --data "$body" "$url/api/auth/login" ||
    skip "the dev Aurral account couldn't sign in"
  cd "$root/Packages/MagpieKit"
  MAGPIE_IT=1 MAGPIE_AURRAL3_URL="$url" swift test --filter AurralLibraryIT --no-parallel
  exit
fi

# Round 14: the localhost stub Aurral 2.13 (dev/aurral-stub), started if not running, for the tests that use it.
export MAGPIE_AURRAL_STUB_URL="$("$root/dev/aurral-stub/start.sh")"
cd "$root/Packages/MagpieKit"
MAGPIE_IT=1 swift test --filter IT --no-parallel
