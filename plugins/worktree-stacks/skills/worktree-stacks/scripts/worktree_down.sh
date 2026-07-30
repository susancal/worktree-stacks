#!/usr/bin/env bash
# Tear down one worktree's docker compose stack, including its volumes.
#
# Runs as worktrunk's pre-remove hook. Takes the worktree path as $1 (worktrunk
# passes {{ worktree_path }}) and falls back to the current repo root.
#
# Why not a bare `docker compose down -v` in the worktree directory: by the time
# the hook runs the directory may already have been moved aside, and with no
# .env to read, compose falls back to the project name in docker-compose.yml,
# which is the PRIMARY worktree's stack. That would tear down the wrong app and
# delete its database. So resolve the project name explicitly and refuse to act
# unless it is both known and different from the primary worktree's.
set -euo pipefail

target=${1:-$(git rev-parse --show-toplevel 2>/dev/null || echo "")}
if [ -z "$target" ] || [ ! -d "$target" ]; then
  echo "worktree_down: no worktree path to act on, skipping" >&2
  exit 0
fi

project_of() {
  grep -E '^COMPOSE_PROJECT_NAME=' "$1/.env" 2>/dev/null | tail -1 | cut -d= -f2
}

# grep exits 1 when the key is absent; with pipefail that would kill the
# script before it can report why, so tolerate it explicitly.
project=$(project_of "$target" || true)
if [ -z "$project" ]; then
  echo "worktree_down: no COMPOSE_PROJECT_NAME in $target/.env, nothing to tear down" >&2
  exit 0
fi

# Never touch the primary worktree's stack.
primary=$(git -C "$target" worktree list --porcelain 2>/dev/null | awk '/^worktree /{print $2; exit}')
if [ -n "$primary" ] && [ "$primary" != "$target" ]; then
  primary_project=$(project_of "$primary" || true)
  if [ -n "$primary_project" ] && [ "$primary_project" = "$project" ]; then
    echo "worktree_down: $project is the primary worktree's stack, refusing" >&2
    exit 0
  fi
fi

echo "worktree_down: removing stack '$project' (containers, networks, volumes)"
docker compose -p "$project" down -v --remove-orphans || true

# A container that runs as root against a bind mount, so it leaves
# root-owned __pycache__ directories the user cannot delete. Left alone they
# make `wt remove` fail to clean up the worktree. Delete them from inside a
# throwaway container, which does run as root, so no sudo is needed.
if [ -d "$target" ]; then
  docker run --rm -v "$target:/wt" alpine:3 \
    sh -c 'find /wt -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null || true' \
    >/dev/null 2>&1 || true
fi
