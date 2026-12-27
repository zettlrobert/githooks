# What runs

## On `pre-commit`

In parallel, on the staged files:

| Files | Tools | Mode |
|---|---|---|
| `*.sh` | shfmt, shellcheck (1) | fix, check |
| `*.py` | ruff format, ruff check | fix, check |
| `*.nix` | nixfmt, deadnix, statix | fix, check |
| `*.yml`, `*.yaml` | prettier, yamllint | fix, check |
| `*.md` | markdownlint-cli2 | fix, check |
| `*.toml` | taplo | fix, check |
| `*.tf`, `*.tfvars` | tofu fmt | fix |
| `Dockerfile`, `Dockerfile.*`, `*.Dockerfile` | hadolint | check |
| `Containerfile`, `Containerfile.*`, `*.Containerfile` | hadolint | check |
| `.forgejo/workflows/*`, `.github/workflows/*` | actionlint | check |
| every staged change | gitleaks | check |
| `*.js`, `*.ts`, `*.json` and friends | biome, opt-in | fix, check |
| `*.css`, `*.scss` | prettier, opt-in | fix |

(1) Plus the optional checks that catch bugs: masked exit codes, `set -e` lost in conditions, `[ ]` in bash,
`case` without a default, unquoted `$?`.

The dockerfile job skips names that end in a code or data extension, such as `containerfile.test.ts` or
`Dockerfile.md`. Scripts without an extension match no job: name them `.sh` or add a job. Opt-in jobs: see
[Configure](configure.md#opt-in-jobs).

## On `commit-msg` and `pre-push`

`commit-msg.sh` checks the message. `pre-push.sh` checks the branch name and keeps `junk` and `stash` commits off
`main`. Both print the rule that failed and a valid example. The rules are in [Conventions](conventions.md).

## Commands

| Command | What it does |
|---|---|
| `githooks-install` | links `.githooks` to the package (a nix GC root) and runs `lefthook install`. Idempotent. Rerun after a fresh clone, a new worktree or an update. With `CI` set it only makes the link. |
| `githooks-coverage` | the file types tracked in this repo and the tools that check them. Always exits 0. |
| `githooks-coverage --summary` | one line, for the end of `just lint` |
| `githooks-outdated [dir...]` | the repos on this machine whose githooks pin or link needs an update, see [Update](update.md#find-the-repos-that-need-an-update). Always exits 0. |

`githooks-coverage` in this repo:

```text
type          files  checked by
msg              36  nothing
md               10  markdownlint
yml               4  prettier, yamllint
yaml              4  prettier, yamllint
sh                4  shfmt, shellcheck
json              3  nothing: add jobs/biome.yml to extends
toml              2  taplo
nix               1  nixfmt, deadnix, statix
in                2  nothing
githooks-coverage: 3 of 9 file types are not checked: msg (36) json (3) in (2)
```

| `checked by` | Means |
|---|---|
| tool names | those tools run on this type at every commit |
| `nothing: add jobs/<job>.yml to extends` | githooks has a job for this type, but this repo hasn't turned it on |
| `nothing (try <tool>)` | githooks has no job for this type; the named tool is the usual choice |
| `nothing` | no job and no known tool, which is fine for fixtures and templates |

gitleaks runs on every staged change, so it isn't listed per type.

## What the package holds

| Part | What it is |
|---|---|
| `bin/lefthook` | the hook runner |
| `bin/` linters | shellcheck, shfmt, ruff, nixfmt, deadnix, statix, yamllint, markdownlint-cli2, taplo, hadolint, actionlint, gitleaks, biome, prettier, tofu |
| `bin/githooks-install`, `bin/githooks-coverage`, `bin/githooks-outdated` | the commands above |
| `share/githooks/lefthook.yml` | the shared base config every repo extends |
| `share/githooks/jobs/biome.yml`, `jobs/prettier.yml` | the opt-in jobs |
| `share/githooks/commit-msg.sh`, `pre-push.sh` | the convention checks |
| `share/githooks/*.yaml`, `*.toml`, `*.json` | the linter rules, one file per tool, from [`configs/`](../configs/) |
| `share/githooks/prettierignore` | files the `yaml` job never formats: `pnpm-lock.yaml` |
| `share/githooks/shellcheckrc`, `editorconfig` | defaults for the editor and the terminal |
