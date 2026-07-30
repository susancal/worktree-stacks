#!/usr/bin/env bash
# Assign this git worktree a port slot and write a managed block to .env.
#
# Slot N reserves the block 8N00-8N19, so the hundreds digit identifies the
# worktree and the last digit always identifies the same service. Slot 0 (the
# primary worktree) keeps whatever ports the project used before, which are
# also the compose defaults, so an untouched checkout behaves as it always did.
#
# Idempotent: re-running keeps this worktree's slot and rewrites the block, so
# scheme changes propagate. Safe against .env copied in from another worktree
# (worktrunk's `wt step copy-ignored` does exactly that): a slot another
# worktree already claims is never reused.
#
# Configure the service list for your project by editing SERVICES below. Each
# entry is "ENV_VAR_NAME:offset-within-slot:port-used-by-slot-0".
set -euo pipefail

SERVICES=(
  "WEBAPP_PORT:0:8000"
  "ADMINER_PORT:1:8001"
  "LOGS_PORT:2:8002"
  "REDIS_UI_PORT:3:8003"
  "MAILPIT_PORT:4:8004"
  "POSTGRES_PORT:10:5432"
  "REDIS_PORT:11:6379"
)

# Prefix for COMPOSE_PROJECT_NAME. Defaults to the primary worktree's directory
# name, so each worktree becomes <repo>-<worktree>.
PROJECT_PREFIX="${WORKTREE_PROJECT_PREFIX:-}"

MARK_START="# --- worktree ports (managed by worktree_ports.sh) ---"
MARK_END="# --- end worktree ports ---"

root=$(git rev-parse --show-toplevel)
env_file="$root/.env"
primary=$(git worktree list --porcelain | awk '/^worktree /{print $2; exit}')

sanitize() { basename "$1" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-'; }
trim() {
  local s=$1
  s=${s#-}
  echo "${s%-}"
}

[ -z "$PROJECT_PREFIX" ] && PROJECT_PREFIX=$(trim "$(sanitize "$primary")")

slot_of() { # slot recorded in a worktree's .env, if any
  grep -E '^WORKTREE_SLOT=' "$1/.env" 2>/dev/null | tail -1 | cut -d= -f2
}

# Slots claimed by OTHER worktrees. Slot 0 is always reserved for the primary
# worktree, whether or not it has written its block yet.
taken=" 0 "
while read -r line; do
  case "$line" in
  "worktree "*)
    wt_path=${line#worktree }
    [ "$wt_path" = "$root" ] && continue
    s=$(slot_of "$wt_path" || true)
    [ -n "$s" ] && taken="$taken$s "
    ;;
  esac
done < <(git worktree list --porcelain)

# Primary worktree is always slot 0. Otherwise reuse this worktree's recorded
# slot, but only if no sibling claims it (see the copy-ignored note above).
slot=""
if [ "$root" = "$primary" ]; then
  slot=0
else
  own=$(slot_of "$root" || true)
  if [ -n "$own" ] && [ "$own" != "0" ] && [[ "$taken" != *" $own "* ]]; then
    slot=$own
  fi
fi

if [ -z "$slot" ]; then
  # Lowest free slot whose base port is not already bound by something else.
  for candidate in $(seq 1 99); do
    if [[ "$taken" != *" $candidate "* ]] &&
      ! nc -z localhost "$((8000 + candidate * 100))" 2>/dev/null; then
      slot=$candidate
      break
    fi
  done
  if [ -z "$slot" ]; then
    echo "worktree_ports: no free slot found (1-99)" >&2
    exit 1
  fi
fi

if [ "$slot" -eq 0 ]; then
  project="$PROJECT_PREFIX"
else
  name=$(trim "$(sanitize "$root")")
  # Worktree dirs are often named <repo>.<branch>; drop the redundant repo
  # prefix so the project reads <repo>-<branch>, not <repo>-<repo>-<branch>.
  name=${name#"$PROJECT_PREFIX"-}
  [ -z "$name" ] && name="wt$slot"
  project="$PROJECT_PREFIX-$name"
fi

# Build the block, and a human-readable map of the same values.
block="$MARK_START"$'\n'"WORKTREE_SLOT=$slot"$'\n'"COMPOSE_PROJECT_NAME=$project"
map=""
base=$((8000 + slot * 100))
for entry in "${SERVICES[@]}"; do
  var=${entry%%:*}
  rest=${entry#*:}
  offset=${rest%%:*}
  default=${rest##*:}
  if [ "$slot" -eq 0 ]; then
    port=$default
  else
    port=$((base + offset))
  fi
  block="$block"$'\n'"$var=$port"
  map="$map"$'\n'"  $(printf '%-20s' "$var") localhost:$port"
  [ "$var" = "WEBAPP_PORT" ] && webapp=$port
done
[ -n "${webapp:-}" ] && block="$block"$'\n'"APP_BASE_URL=http://localhost:$webapp"
block="$block"$'\n'"$MARK_END"

# Strip any existing managed block (including one copied from another
# worktree), then append the fresh one.
touch "$env_file"
tmp=$(mktemp)
awk -v s="$MARK_START" -v e="$MARK_END" \
  '$0==s{skip=1} !skip{print} $0==e{skip=0}' "$env_file" >"$tmp"
mv "$tmp" "$env_file"
printf '%s\n' "$block" >>"$env_file"

printf '\n  %s is slot %s (compose project: %s)%s\n\n' \
  "$(basename "$root")" "$slot" "$project" "$map"
