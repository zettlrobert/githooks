# Design: shared git hooks and linters as a nix flake

Date: 2026-10-11. Status: approved; reviewed by three fresh-eyes reviews the same day (lefthook lab, scripts, nix),
findings folded in. Hooks and tests implemented, flake pending. Scope: personal repos and own orgs (zettlrobert,
blckbrd-org, zerodev-solutions, luminaria-life). Work repos keep their own tooling. Adoption is opt-in per
repo; `homelab` goes first.

## Goal

One setup, maintained in this repo, that gives every adopting repo the same formatters, linters, commit-message
and branch-name rules, runnable identically from a git hook, from `just lint`, and in Forgejo Actions. No
network at hook time. Tool versions pinned through nix, not through a second version list.

## Decisions

| Decision | Alternative rejected | Reason |
|---|---|---|
| lefthook as the hook runner | prek/pre-commit, git-hooks.nix alone, hk | Only lefthook has fix-and-restage of staged files (`stage_fixed`), parallel jobs and glob filtering in plain YAML. prek and git-hooks.nix fail the commit on a formatting change instead of fixing it. hk has the best mechanics but is a year old with a breaking v2 last month and a Pkl config. |
| Tools and config delivered as one nix package from this repo | lefthook `remotes` (git clone at install), pre-commit hook repos (clone and build per hook) | Store paths: fetched once when the input is locked, offline afterwards, pinned in the consumer's `flake.lock`. Two consumers pin it: each repo's dev shell (CI) and `nix-profiles` core-packages (global PATH). |
| `extends` a path inside the repo (`.githooks/...`) | `LEFTHOOK_CONFIG`, remotes | `.githooks` is a symlink to the store path, created by `githooks-install` and registered as a GC root, so garbage collection cannot dangle it. A fresh clone, a new worktree or a wiped store still can, and lefthook silently ignores a missing `extends` target, so the per-repo file carries a guard job that fails the commit until `githooks-install` has run. |
| `rc` file with the package's `bin` baked in, referenced by the relative path `.githooks/share/githooks/lefthookrc` | relying on the dev shell or the global profile being active | GUI git and plain terminals run hooks without either: the installed stub sources `rc` before it looks for lefthook. Verified in the lab. `rc` applies to git-invoked hooks only, not to `lefthook run`, so `just lint` runs inside the dev shell. |
| `symlinkJoin` plus `postBuild` for the package | `buildEnv`, `substituteAll` | `$out` is in scope in `postBuild`, so the rc file and the base config get the real store path; `substituteAll` is deprecated. No `git` or `coreutils` in the package: hooks run from a git process that already has them, and `bin/git` would collide with nix-profiles core. Closure about 350 MiB, dominated by node (markdownlint-cli2) and python (yamllint, actionlint). |
| Consumers set `inputs.githooks.inputs.nixpkgs.follows = "nixpkgs"` | this flake's own nixpkgs pin everywhere | One toolchain closure and one nixpkgs source per repo (CI's persisted store would otherwise carry a second ~400 MiB closure). A consumer's nixpkgs bump can change formatter output; the PR check shows it. This flake keeps its own pin for `nix flake check`. |
| `bin/githooks-install` in the package, called by the shell hook | shell hook logic inline in nix | One script, with the store path baked in, serves flake repos (shell hook calls it) and repos without a flake (`nix profile add github:zettlrobert/githooks && githooks-install`). `extends: ~/.nix-profile/...` does not work: lefthook expands neither `~` nor env variables. |
| One tool set for all languages, jobs filtered by `glob` | per-language sub-packages chosen per repo | A job whose glob matches no staged file is skipped, so a repo never declares which linters it needs. Cost is disk, once, in the store. Repos can still disable a base job by name with `skip: true`. |
| Biome is opt-in: shipped as `jobs/biome.yml`, not in the base | biome in the base with a per-repo opt-out | The idiomatic choice for JavaScript repos is the toolchain the repo already declares (eslint, prettier). A repo that wants biome adds the file to its `extends` list. The binary stays in the package. |
| Keep `junk` and `stash` as distinct temporary types | one `wip` type | Same enforcement (pre-push keeps both off `main`), different intent: `junk` is dirty work on a branch to be squashed or rebased away before merge; `stash` is a WIP snapshot committed instead of `git stash`, so it survives branch switches and can be pushed to a backup branch. Git's own stash never runs the commit-msg hook, so the two never collide. `wip` stays a branch prefix only. |
| Prettier formats YAML, in the base `yaml` job before yamllint | yamlfmt, as first planned | yamlfmt's `retain_line_breaks` options rewrite blank lines to a `#magic___^_^___line` comment before parsing, and the marker reaches the data. Tested on yamlfmt 0.21.0 on 14 inputs: 6 values changed with `retain_line_breaks_single`, 5 with `retain_line_breaks` (quoted multi-line strings, block scalars with trailing spaces, `\|+` chomping), and doubled blank lines inside a `\|` block collapsed. Without retention every blank line goes. It also always strips a leading `---` (upstream #333), and `trim_trailing_whitespace` turns a `\|` scalar at end of file into `\|-`. Prettier passed all 14, keeps `---` and comments, and was already in the package for CSS. On homelab's 40 YAML files it changed no parsed value. |
| Prettier YAML double quotes, `pnpm-lock.yaml` ignored through a shipped `prettierignore` | one setting for all file types; a lefthook `exclude` | `singleQuote` would rewrite compose files, whose idiom is `"..."`. pnpm regenerates its lockfile, so formatting it churns on every install. A lefthook `exclude` would also take the file away from yamllint. A repo `.prettierignore` still applies. |
| Parallel read of YAML during a format is accepted | `parallel: false`; a sequential group | `actions` and homelab's `compose` job read files the `yaml` job may be writing. Only an unformatted file is exposed, and the worst case is a failed commit that passes on retry. A group would stop the documented `name: yaml` override, and `parallel: false` slows every commit. |
| `tofu fmt` for `*.tf`, `*.tfvars`, in the base | terraform (unfree); an opt-in job | OpenTofu is free, needs no init and no network, and a job with no matching file is skipped. `core-packages` also lists opentofu; with `follows` both are one store path, so `buildEnv` sees no collision. |
| Containerfiles run through the `dockerfile` job | a separate job | Same tool and same config. lefthook globs are case-insensitive and `*` crosses `/`, so `src/containerfile.ts` matches `Containerfile.*`. An `exclude` of code and data extensions (`*.ts`, `*.json`, `*.md`, ...) keeps such files away from hadolint, which cannot parse them: stealth-fetch's `test/containerfile.test.ts` failed every commit. `glob_matcher: doublestar` would fix the matching too, but changes every job for every consumer. |
| CSS and SCSS are opt-in, `jobs/prettier.yml` | in the base | holy-rolly-website runs its own Prettier at `printWidth` 80. `--config` overrides that, and its `prettier --check .` then fails, so it must not opt in. |
| markdownlint-cli2 | rumdl | The standard tool and config format; rumdl is faster but at 0.2.x. Swap later if commit time suffers. |
| nixfmt (RFC 166) | alejandra, nixpkgs-fmt | The formatter nixpkgs enforces. nixpkgs-fmt is archived. |
| gitleaks in the hook, nothing else for secrets | trufflehog | MIT, static, offline; trufflehog verifies secrets over the network and is AGPL. |
| Conventions: 14 commit types, lowercase, 120 chars, `<type>/<slug>` branches | commitlint `config-conventional` as is | Matches Conventional Commits; adds `devops`, `junk`, `stash` (throwaway types, blocked from `main` by pre-push) and `revert`. 120 instead of 100 is a solo-workflow choice. |
| shellcheck with five optional checks: `check-extra-masked-returns`, `check-set-e-suppressed`, `require-double-brackets`, `add-default-case`, `quote-safe-variables` | `enable=all`; default checks only | Each of the five flags a real failure mode (lost exit code, `set -e` silently off, `[ ]` pitfalls in bash, unhandled `case`). `enable=all` is dominated by `require-variable-braces` (SC2250): 253 of 296 findings in homelab, all style. Passed by flag, so a repo `.shellcheckrc` can still `disable=` any of them. |
| Repo overrides: `.markdownlint-cli2.yaml` and `.shellcheckrc` merge with the shared rules; other tools need a replacement job | one override mechanism for every tool | markdownlint-cli2 merges a repo `.markdownlint-cli2.yaml` (also per directory) over `--config`; a repo `.markdownlint.yaml` replaces it instead (verified: MD024, MD033 back to defaults). yamllint, hadolint, actionlint and gitleaks take `-c` and ignore repo files. Line length stays 120 in the base; note repos (Obsidian, one paragraph per line: 5,936 prose lines over 120 in the vault) set `MD013: false`. |
| yamllint `octal-values` as errors; not `quoted-strings: only-when-needed`, not `empty-values` | the horizon yamllint set as is | `mode: 0644` is 420 in YAML 1.1. `quoted-strings` flagged 160 compose idioms in homelab (`TZ: "Europe/Berlin"`, healthcheck arrays); `empty-values` flags the compose named-volume form `name:`. |
| hadolint ignores DL3008, DL3018, DL3013 | pinning apt, apk and pip versions in Dockerfiles | Old versions leave the distro index and break rebuilds; Renovate tracks the base image tag, Python pins belong in a lock file. |
| `editorconfig` shipped as a template the repo copies | linking it from the package | Editors look for `.editorconfig` in the repo tree only; there is no extends. Markdown `indent_size` is unset (list continuations indent to the marker, markdownlint owns it); tabs for Makefile, Caddyfile, Go. |
| `just lint` = `lefthook run pre-commit --all-files --no-stage-fixed` plus `gitleaks dir .`; CI runs `just lint` and then `git diff --exit-code HEAD` | a second check-only hook | One job list for hook, terminal and CI. `--no-stage-fixed` because `stage_fixed` otherwise `git add`s every matched tracked file, including a developer's unrelated pending edits (verified). The staged-mode gitleaks job sees nothing under `--all-files`, hence the directory scan. In CI a formatter change leaves a diff and fails the run. |

## Package layout (`githooks` flake)

```text
flake.nix                        # packages.<system>.default (symlinkJoin + postBuild), devShell, checks
lefthook.yml                     # shared base: hooks, jobs, globs, rc, assert_lefthook_installed
jobs/biome.yml                   # opt-in job file: a repo adds it to its extends list
jobs/prettier.yml                # opt-in CSS and SCSS job
bin/githooks-install.in          # link .githooks as a GC root, lefthook install; skips in CI; @out@ substituted
bin/githooks-coverage            # advisory: tracked file types and the tools that check them, opt-in state per repo
bin/githooks-outdated.in         # advisory: repos on this machine whose githooks pin or link needs an update; @jq@ substituted
hooks/commit-msg.sh              # conventions, see below (done)
hooks/pre-push.sh                # branch pattern, junk/stash guard (done)
configs/markdownlint.yaml        # line length 120, tables and code blocks exempt, MD024 siblings only
configs/yamllint.yaml            # relaxed base, line length 120, document-start off, octal values are errors
configs/hadolint.yaml            # no version pins for apt, apk, pip; fail on warning
configs/editorconfig             # template a repo copies to .editorconfig (not extendable)
configs/shellcheckrc             # the shell job's optional checks, for ~/.config/shellcheckrc (drift-tested)
configs/actionlint.yaml          # self-hosted-runner labels: [docker], else "label docker is unknown"
configs/gitleaks.toml            # default rules plus the pass/placeholder allowlist
configs/biome.json               # format + recommended lint
configs/prettier.json            # 2 spaces, 120 columns, single quotes, double quotes for YAML
configs/prettierignore           # what the yaml job never formats: pnpm-lock.yaml
configs/taplo.toml
tests/run.sh, tests/commit-msg/  # fixture tests for the hook scripts and commands plus config drift checks (81 checks)
.forgejo/workflows/check.yml     # CI: just check and just lint on every PR and push to main
renovate.json                    # Renovate: weekly flake.lock refresh (the tool bump) and the workflow actions
docs/*.md                        # one doc per topic, see the docs outline below
docs/design.md                   # this file
README.md                        # overview, quickstart, links to docs/
```

Installed as `$out/bin/*` (lefthook, every linter, `githooks-install`) and `$out/share/githooks/` (configs,
scripts, the base `lefthook.yml`, the generated `lefthookrc` with `PATH=$out/bin:$PATH`).

Tool set (nixpkgs pin at build): lefthook, shellcheck, shfmt, ruff, nixfmt, statix, deadnix, yamllint,
markdownlint-cli2, taplo, hadolint, actionlint, opentofu, biome, prettier, gitleaks. No git, no coreutils (see Decisions).

## Per-repo contract

1. `flake.nix`: input `githooks` with `inputs.nixpkgs.follows = "nixpkgs"`, the package in the dev shell
   packages, and `githooks-install` appended to the existing `shellHook`. The script runs
   `nix-store --realise <pkg> --add-root .githooks` (one command: symlink plus GC root; `--indirect` is a
   no-op on current nix) and `lefthook install` (idempotent; re-renders the stubs when the merged config
   changes). With `CI` set it only makes the symlink: `lefthook run` needs no stubs, and the persisted CI
   store must not collect a GC root per run. Outside a git repo, or without a `lefthook.yml`, it refuses
   with exit 1 and says what to add. Each git worktree needs its own `.githooks`.
2. `lefthook.yml`, committed (the canonical consumer file):

   ```yaml
   # Shared hooks from github:zettlrobert/githooks. .githooks is a symlink into the nix store, made by
   # githooks-install (run it once per clone and per worktree). Repo-specific jobs below merge with the base.
   extends: [".githooks/share/githooks/lefthook.yml"]

   pre-commit:
     jobs:
       - name: githooks-present
         run: >-
           test -f .githooks/share/githooks/lefthook.yml
           || { echo "githooks: .githooks is missing or dangling, run githooks-install" >&2; exit 1; }

   pre-push:
     jobs:
       - name: githooks-present
         run: >-
           test -f .githooks/share/githooks/lefthook.yml
           || { echo "githooks: .githooks is missing or dangling, run githooks-install" >&2; exit 1; }
   ```

   The guard is there because lefthook silently ignores a missing `extends` target: without it a dangling or
   missing `.githooks` (fresh clone, new worktree, store wiped) lets every commit through. `githooks-install`
   must run once per git worktree, since `.githooks` lives in the worktree.
   Repo-specific jobs go under it and merge with the base. Opt-out of a base job: same job name with `skip: true`.
   Opt-in to biome: `extends: [".githooks/share/githooks/lefthook.yml", ".githooks/share/githooks/jobs/biome.yml"]`.
3. `.gitignore`: `.githooks`, `lefthook-local.yml`.
4. `justfile`: `lint` recipe = `lefthook run pre-commit --all-files --no-stage-fixed`, then
   `gitleaks dir . -c .githooks/share/githooks/gitleaks.toml`, then `githooks-coverage --summary`.
5. CI: `nix develop --command just lint && git diff --exit-code HEAD` as a step after the existing checks.
6. Without a flake (JavaScript repos with only `package.json`): `nix profile add github:zettlrobert/githooks`,
   then `githooks-install` in the repo; same `lefthook.yml` and `.gitignore` lines.

Bump: `nix flake update githooks` in the repo; the same in `nix-profiles`. The two pins may drift; each
consumer has its own complete copy.

## Hook jobs (base `lefthook.yml`)

pre-commit, `parallel: true`, `{staged_files}` filtered by glob, formatters with `stage_fixed: true`:

| Glob | Command | Mode |
|---|---|---|
| `*.sh` | `shfmt -w`, then `shellcheck -o <five optional checks>` (one piped group, so the check sees the formatted file under `parallel: true`) | fix, check |
| `*.py` | `ruff format`, `ruff check --fix` | fix, check |
| `*.nix` | `nixfmt`, `statix check`, `deadnix --fail` | fix, check, check |
| `*.{yml,yaml}` | `prettier --write --config <config> --ignore-path <shipped, .gitignore, .prettierignore>`, then `yamllint -c <config>` | fix, check |
| `*.{tf,tfvars}` | `tofu fmt` | fix |
| `*.md` | `markdownlint-cli2 --fix --config <config>` | fix |
| `*.toml` | `taplo fmt`, `taplo check` | fix, check |
| `Dockerfile*`, `*.Dockerfile`, `Containerfile*`, `*.Containerfile` | `hadolint` | check |
| `.forgejo/workflows/*.y*ml`, `.github/workflows/*.y*ml` | `actionlint -config-file <config>` | check |
| `*.{js,mjs,cjs,ts,tsx,json,jsonc}` | `biome check --write --no-errors-on-unmatched --config-path <config>` | fix, check; opt-in via `jobs/biome.yml`, not in the base |
| `*.{css,scss}` | `prettier --write --config <config>` | fix; opt-in via `jobs/prettier.yml`, not in the base |
| all staged | `gitleaks git --pre-commit --staged --no-banner -c <config>` | check |

commit-msg: `hooks/commit-msg.sh`. pre-push: `hooks/pre-push.sh`. `assert_lefthook_installed: true` so a
missing runner fails the commit instead of letting it through (verified: without it the stub exits 0). It only
applies once the base config is loaded; the `githooks-present` guard job in the per-repo file covers the
missing-base case. CI runs `just lint` and follows it with `git diff --exit-code HEAD`, so a formatter
change fails the run.

Not in hooks: vale (style sync needs network), osv-scanner, trivy and grype (vulnerability databases need network;
a CI-only job is the option), trufflehog, tests, `docker compose config` (repo-specific job in
homelab, needs the docker CLI from that repo's shell).

## Coverage report (`githooks-coverage`)

Lefthook ignores files that match no glob, so nothing says when a repo gains a file type without a job.
`githooks-coverage` lists the tracked extensions (`git ls-files`) with counts and names the tools that check each
one. For an opt-in type it reads the repo's `lefthook.yml` and `lefthook-local.yml` to see whether the job file is
in `extends`, and says which file to add when it is not. For a type no job covers it names the usual tool when the
script knows one (go: golangci-lint, rust: rustfmt and clippy). Always exits 0; `--summary` prints one line, which
`just lint` shows at the end. It is a report for the developer and the maintenance signal for this package: a type
that keeps showing up unchecked across repos gets a job and a config here. The known-types table lives in the
script, the base config stays the only list of what runs, and `tests/run.sh` fails when the script's `base` and
`optin` types differ from the extensions in the job globs.

## Update scanner (`githooks-outdated`)

Each repo pins githooks on its own, so nothing says which repos fell behind. `githooks-outdated` finds every
`flake.lock` with a `githooks` input under the given directories and reports the pin (`newest`, `behind`) and the
`.githooks` link (`ok`, `stale`, `missing`, `dangling`, `foreign`, `unused`) with the fix. States and their effects
are in `docs/update.md`.

| Decision | Alternative rejected | Reason |
|---|---|---|
| Report only, print the fix | an `--update` flag | A pin bump can change formatter output, which needs `just lint` and a commit in that repo. |
| Newest commit from `git ls-remote`, falling back to the newest pin in the scan | always the network; always local | Works offline without a flag; the summary names which one was used. |
| `stale` = link older than `flake.lock` (`find -newer`) | `nix eval` of each dev shell | No evaluation: 20 repos scan in about 1.5 s, plus about 1 s for `git ls-remote`. The exact check is the planned `--deep`. |
| jq by store path (`@jq@`), not in `bin/` | parse `flake.lock` with sed; jq on the package PATH | The lock is JSON. A `bin/jq` could collide with a jq in the user's profile. |
| `NIX_STORE_DIR` for the store prefix | a hardcoded `/nix/store` | Nix's own variable, and it lets the fixture tests fake a store. |

## Conventions (the two scripts)

commit-msg, first line:

- `type(scope)!: description`; scope `[a-z0-9._/-]+` optional, `!` optional.
- type in: build chore ci devops docs feat fix junk perf refactor revert stash style test.
- description: starts with a lowercase letter or digit, then `a-z 0-9 space _ / . , + : ; = ( ) ' > -`, ends
  with a letter, digit or `)`, so no trailing period; at least 5 characters. Whole subject at most 120
  characters. The spec's first character set rejected 34 of 150 real homelab subjects (parentheses, colons);
  this one accepts all conventional ones and still rejects Renovate's `Update … Docker tag` form.
- Accepted as is: `Merge …`, `Revert "…"`, `Reapply "…"`, `fixup! …`, `squash! …`, `amend! …`.
- Comment lines are stripped first (`core.commentChar`/`commentString` aware) and everything after a
  `git commit -v` scissors line is ignored; an empty message exits 0 and lets git abort with its own message.
- Any remaining line: reject attribution of an AI tool: `Co-Authored-By` naming Anthropic, Claude, Copilot,
  ChatGPT, Gemini or OpenAI; `noreply@anthropic.com`; `Generated with …` naming one of them;
  `Claude-Session:`; the robot emoji. Checked before the git-subject shortcut, so a merge cannot smuggle a
  trailer. Bare product names stay legal: a commit about the Claude Code dotfiles passes.

pre-push:

- Reads git's stdin lines (`<local ref> <local sha> <remote ref> <remote sha>`), so `git push origin
  other-branch` and `HEAD:refs/heads/x` are judged by the remote ref; deletions (all-zero local sha) and tags
  are ignored. The old script used the checked-out branch and was wrong for both.
- Branch: `^(build|chore|ci|devops|docs|feat|fix|junk|perf|refactor|revert|stash|style|test|renovate|wip)/([0-9]+/)?[a-z0-9._-]+$`,
  or `main`/`master`.
- When pushing to `main`/`master`: refuse if any commit in `<remote sha>..<local sha>` has type `junk` or
  `stash`; for a new or unfetched remote branch the range is `<local sha> --not --remotes=<remote>`.

Both scripts print the rule that failed and an example of a valid value.

## Docs outline

The README is the front page: what it is (three sentences), how it works (five bullets on lefthook and the
`.githooks` link), a copy-paste quickstart for a flake repo, and a table linking one doc per topic. The topic docs
are the manual usage guide:

| Doc | Covers |
|---|---|
| `adopt-a-repo.md` | flake and non-flake repos, the `just lint` recipe, CI, repo-specific jobs |
| `where-it-runs.md` | repo dev shell, NixOS host (`lib.mkGithooks`), nix profile; which version runs |
| `what-runs.md` | the job table with fix/check, the two hooks, the commands, the package contents |
| `conventions.md` | each rule with one valid and one invalid example, `junk` and `stash`, what never runs the hook |
| `configure.md` | repo override files, replacing a job by name, opt-in jobs, editor and terminal setup |
| `update.md` | `githooks-outdated` and its states, each pin and its command, this repo's Renovate PRs, the biome migration |
| `troubleshooting.md` | symptom and fix table |
| `development.md` | recipes, layout, CI |

## Verification

- `tests/run.sh`: 36 commit-msg fixtures, 13 pre-push cases, 14 `githooks-coverage` checks, 11 `githooks-outdated`
  checks (each pin and link state, offline fallback, `--offline`) and 4 drift
  checks (shellcheckrc vs the shell job's `-o` list, coverage types vs the base and opt-in globs, `.editorconfig`
  vs the shipped template),
  81 checks, run by `just test` and by `nix flake check` (sandbox: git in `nativeBuildInputs`,
  `HOME=$TMPDIR`, no network). `just lint` and the flake check read the optional shellcheck checks from
  `configs/shellcheckrc` via `--rcfile`; only the shell job keeps `-o`, so a repo `.shellcheckrc` still wins.
- CI: `.forgejo/workflows/check.yml` runs `nix flake check` and `just lint` plus `git diff --exit-code HEAD` on
  the homelab runner, with the same image and store volume as homelab's `check.yml`. The flake check runs
  outside `nix develop`: the image (Nix 2.28) builds with `sandbox = false`, so the dev shell's environment
  leaks into the test derivation, which then fails in `unpackPhase`. Reproduced in the image on 2026-10-24.
- `tests/integration.sh`: 66 end-to-end checks in a consumer repo against the built package, also run by
  `nix flake check`. Besides the basics it proves each shared rule change of 2026-10-15 blocks or passes as
  intended: an optional shellcheck check (SC2312), a yaml octal, an unpinned `apk add` accepted while a
  hadolint warning blocks, sibling duplicate headings, and a repo `.markdownlint-cli2.yaml` relaxing MD013. Each
  formatter job proves a fix lands in the commit and an unrelated commit skips it; the YAML checks also cover empty
  yamllint output, kept comments and `---`, unchanged scalar values, the lockfile, a blocked commit leaving the fix
  unstaged in the worktree, and a partly staged file. The shipped `biome.json` must load on the packaged biome with
  no migration notes and still run the recommended rules, so a nixpkgs bump that needs a config migration fails CI.
- Lefthook behaviour proven in a scratch lab on 2026-10-11 (lefthook 2.1.14): relative `extends` resolves
  against the repo root from any subdirectory through a symlink outside the repo; `rc` from the extended file
  is sourced by the installed stub; jobs merge by name and `skip: true` disables a base job; `stage_fixed`
  lands fixes in the commit and a failing check keeps them staged; `--all-files` means `git ls-files`
  (untracked files are not inspected); `lefthook install` makes no network calls without `remotes`.
- homelab after integration: `just lint` clean after the baseline commit; a commit with a deliberately
  unformatted `.sh` file gets fixed and re-staged; a commit titled `Fix: Thing` is rejected; `check.yml`
  green with the new step; a run with an unformatted file goes red at `git diff --exit-code`.
- Timing target: a typical commit (one or two files) under 2 s; measured and recorded in the README.

## Rollout

1. This repo: implement, test, README, push to GitHub and Forgejo.
2. homelab: contract, `docker compose config -q` job, `just lint`, CI step, baseline commit of auto-fixes,
   `docs/linting.md` (how to run, what runs, how to bump, troubleshooting).
3. nix-profiles: add the package to core-packages (global PATH for GUI git and plain terminals; no `bin/git`
   collision because the package ships none).
4. Vault: recipe "Add the shared git hooks to a repo", concept note on hooks-from-the-store; update the
   git-conventions rule in the configurations repo (it still says the hook runs trunk).
5. Other repos: opt in when touched, using the recipe.

## Settled (2026-10-11, lab and lefthook source)

All three former open points resolved in favour of the design; no fallback is needed. Two behaviours to
document for users: `rc` is sourced by git-invoked hooks only, so `just lint` runs inside the dev shell; the
installed stubs bake the rc path, and `lefthook install` re-renders them on a bump, so a GUI commit between a
bump and the next `nix develop` runs the previous, GC-rooted package. `assert_lefthook_installed` guards the
runner, not the base config: lefthook ignores a missing `extends` target, so the per-repo guard job is what
catches a missing `.githooks`.
