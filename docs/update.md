# Update

Tool versions come from nixpkgs, so updating means moving a nixpkgs pin. Each place in
[Where it runs](where-it-runs.md) has its own pin.

| What | Command |
|---|---|
| a repo with a flake | `nix flake update githooks && nix develop` |
| a nix profile install | `nix profile upgrade githooks`, then `githooks-install` in each repo without a flake |
| yggdrasil profile hosts | `./update-flakes.sh profiles` in yggdrasil (moves `nixpkgs-unstable` and `githooks`) |
| yggdrasil NixOS hosts | the configs and scripts move with the `githooks` input; the tools move with the host's nixpkgs |

A consumer's update can change formatter output. Run `just lint` and commit the result, or CI fails on the diff.

## Find the repos that need an update

```bash
githooks-outdated                 # scans ~/repositories
githooks-outdated ~/work ~/src    # or the directories you name
```

It lists every repo whose `flake.lock` has a `githooks` input and prints the fix for each. It changes nothing.

```text
repo                          commit     age  pin     link      action
forgejo/zettlrobert/homelab   83a6661    53d  behind  stale     nix flake update githooks && nix develop
forgejo/zettlrobert/tour-kit  6470711    11d  newest  ok        -
forgejo/zettlrobert/yggdrasil 6470711    11d  newest  unused    -
githooks-outdated: 1 of 3 repos need an update; newest 6470711, from https://github.com/zettlrobert/githooks
```

`commit` is the githooks commit the repo locks, and `age` is how old that commit is.

### `pin`: is the repo on the newest githooks?

| State | Means | If you leave it |
|---|---|---|
| `newest` | the repo locks the newest githooks commit | nothing to do |
| `behind` | the repo locks an older commit | the repo checks with older rules and tool versions, and fixes made since never reach it |

### `link`: does `.githooks` point at the right package?

| State | Means | If you leave it | Fix |
|---|---|---|---|
| `ok` | a nix store package, linked after the lock last changed | hooks run the repo's pinned tools | - |
| `stale` | the lock changed after the link was made: nobody entered the dev shell since | commits run the old tools while CI runs the new ones, so CI can fail on what passed locally | `nix develop` |
| `missing` | the repo has a `lefthook.yml` but no `.githooks` | the guard job blocks every commit; a repo without guard jobs commits unchecked | `nix develop` |
| `dangling` | the link points at a store path that no longer exists (wiped store, copied repo) | same as `missing` | `nix develop` |
| `foreign` | the link points outside the store, for example at another repo's `.githooks` | the repo runs whatever that other repo has, and changes when it does | `nix develop` |
| `unused` | the repo has the input but no `lefthook.yml` (yggdrasil installs the package on hosts) | nothing hooks this repo; only the pin matters | - |

`stale` compares file times, so a `git pull` that changes `flake.lock` also counts. Entering the dev shell clears it.

### Without network

The newest commit comes from `git ls-remote` against the source the repos lock. Without network, the scanner uses
the newest pin it found and the summary says `(offline)`, so `newest` then means newest on this machine.
`--offline` skips the network try.

### Not covered

- Repos without a flake: they follow the host install, see [Where it runs](where-it-runs.md).
- Whether `ok` is the exact build of the lock. A planned `--deep` would check it with `nix eval` of each dev shell,
  at a few seconds per repo.

## This repo

This repo's tool versions move with its own `flake.lock`. Renovate (the homelab workflow) opens a weekly PR that
refreshes it, and one per workflow action. Don't merge either before the check workflow is green.

By hand:

```bash
nix flake update
just check
```

## When biome needs a migration

The check fails on `biome.json loads without migration notes` when the new biome deprecates something in
`configs/biome.json`. The build sets the `$schema` version, so a newer biome alone needs no change. Fix it on the
update branch:

```bash
nix develop --command biome migrate --write --config-path configs/biome.json
```

Then set `linter.rules.preset` back to `"recommended"`: the migration writes `"none"`, which turns every lint rule
off. `just check` passes again when both biome checks are green.
