# worktree-stacks

A Claude Code plugin for people who keep several git worktrees of the same
docker compose project checked out at once and want to run all of them.

Fixed host ports in a compose file mean only one worktree can run. This gives
each worktree its own compose project, its own port block, and its own
database, and (with [worktrunk](https://worktrunk.dev)) makes a brand new
worktree start itself.

## The idea

Each worktree gets a numbered **slot**. Slot N owns ports `8N00-8N19`, so the
hundreds digit tells you the worktree and the last digit always tells you the
service:

| | slot 0 (primary) | slot 1 | slot 2 |
|---|---|---|---|
| web app | 8000 | 8100 | 8200 |
| db admin UI | 8001 | 8101 | 8201 |
| mail catcher | 8004 | 8104 | 8204 |
| postgres | 5432 | 8110 | 8210 |

Slot 0 is the primary worktree and keeps the project's original ports, so
nothing changes for anyone who does not opt in.

## Install

```
/plugin marketplace add Susancal/worktree-stacks
/plugin install worktree-stacks
```

Then, in a repo you want to set up:

> set up per-worktree docker compose stacks

Claude reads the skill and adapts the pattern to that repo: its compose
services, its task runner, its migrate and seed commands.

## What you get

- `scripts/worktree_ports.sh` in your project, assigning slots and writing a
  managed block into `.env`
- `scripts/worktree_down.sh`, a teardown that resolves the compose project
  explicitly and refuses to touch the primary worktree's stack
- a `ports` target that prints the current worktree's URLs
- worktrunk hooks: auto-start on `wt switch --create`, teardown on `wt remove`
- optionally, your Claude Code status line showing each session's own app URL

## Scope

Built for one specific setup: docker compose, a Makefile-ish task runner,
worktrunk, and a `.env` file. Plain `git worktree` users get everything except
the auto-start hooks. It is not trying to be universal; the skill explains the
pattern well enough to adapt by hand.

The most valuable part is arguably the "Gotchas that cost real time" section of
the skill, which documents the failure modes that are silent rather than loud.
Both of the worst ones were found the hard way, by doing this to a real project:

- Host-run seed scripts default to a hard-coded port and cheerfully write into
  the *original* worktree's database while reporting success.
- A naive `docker compose down -v` as a teardown hook can target the primary
  worktree's stack and delete its database, because the hook runs after the
  worktree has been moved aside and compose falls back to the project name in
  the compose file.
