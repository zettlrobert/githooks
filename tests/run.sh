#!/bin/sh
# Fixture tests for hooks/commit-msg.sh and hooks/pre-push.sh. Run: tests/run.sh   (exit 0 = all pass)
# commit-msg: every tests/commit-msg/pass/*.msg must exit 0, every tests/commit-msg/fail/*.msg must exit 1.
# pre-push: stdin ref lines against a temp repo with a bare remote.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
HOOKS="$HERE/../hooks"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
fail=0
n=0
ok() {
  n=$((n + 1))
  printf 'ok   %s\n' "$1"
}
nok() {
  n=$((n + 1))
  fail=$((fail + 1))
  printf 'FAIL %s\n' "$1"
}

# --- commit-msg ---------------------------------------------------------------
git init -q "$TMP/cm" && cd "$TMP/cm" && git config user.email t@t && git config user.name t
for f in "$HERE"/commit-msg/pass/*.msg; do
  case $f in *commentchar-semicolon*) git config core.commentChar ';' ;; *) ;; esac
  if sh "$HOOKS/commit-msg.sh" "$f" 2>/dev/null; then ok "accept $(basename "$f")"; else nok "accept $(basename "$f")"; fi
  git config --unset core.commentChar 2>/dev/null || true
done
for f in "$HERE"/commit-msg/fail/*.msg; do
  if sh "$HOOKS/commit-msg.sh" "$f" 2>/dev/null; then nok "reject $(basename "$f")"; else ok "reject $(basename "$f")"; fi
done

# --- pre-push -----------------------------------------------------------------
git init -q --bare "$TMP/remote.git"
git init -q -b main "$TMP/pp" && cd "$TMP/pp" && git config user.email t@t && git config user.name t
git remote add origin "$TMP/remote.git"
echo a >a && git add a && git commit -q -m 'feat: base' && git push -q origin main
BASE=$(git rev-parse HEAD)
echo c >c && git add c && git commit -q -m 'feat: fine' && FINE=$(git rev-parse HEAD) # clean on top of BASE
git checkout -q -b feat/y && echo b >b && git add b && git commit -q -m 'junk: wip stuff' && JUNK=$(git rev-parse HEAD)
git checkout -q main
Z=0000000000000000000000000000000000000000
pp() { # $1 expected exit, $2 label, stdin = ref lines
  if printf '%s\n' "$3" | sh "$HOOKS/pre-push.sh" origin "$TMP/remote.git" >/dev/null 2>&1; then got=0; else got=1; fi
  if [ "$got" = "$1" ]; then ok "pre-push $2"; else nok "pre-push $2 (got $got, want $1)"; fi
}
pp 1 "junk commit onto main" "refs/heads/main $JUNK refs/heads/main $BASE"
pp 0 "junk commit onto a feature branch" "refs/heads/feat/y $JUNK refs/heads/feat/y $Z"
pp 1 "new main containing junk" "refs/heads/main $JUNK refs/heads/main $Z"
pp 0 "clean range onto main" "refs/heads/main $FINE refs/heads/main $BASE"
pp 0 "valid branch with number" "refs/heads/feat/123/add-thing $FINE refs/heads/feat/123/add-thing $Z"
pp 0 "valid devops branch" "refs/heads/devops/lint-flake $FINE refs/heads/devops/lint-flake $Z"
pp 0 "valid renovate branch" "refs/heads/renovate/docker-tags $FINE refs/heads/renovate/docker-tags $Z"
pp 1 "uppercase branch" "refs/heads/bad/Name $FINE refs/heads/bad/Name $Z"
pp 1 "old feature type" "refs/heads/feature/x $FINE refs/heads/feature/x $Z"
pp 1 "no slug" "refs/heads/feat/ $FINE refs/heads/feat/ $Z"
pp 0 "delete line" "(delete) $Z refs/heads/feat/y $FINE"
pp 0 "tag line" "refs/tags/v1 $FINE refs/tags/v1 $Z"
pp 0 "HEAD pushed to a valid branch" "HEAD $FINE refs/heads/junk/zz $Z"

# --- shared config drift ------------------------------------------------------
# the shell job's -o list and configs/shellcheckrc (the editor's copy) must name the same optional checks
job=$(sed -n 's/.*shellcheck -o \([a-z,-]*\).*/\1/p' "$HERE/../lefthook.yml" | tr ',' '\n' | sort)
rc=$(sed -n 's/^enable=//p' "$HERE/../configs/shellcheckrc" | sort)
if [ -n "$job" ] && [ "$job" = "$rc" ]; then ok "shellcheckrc matches the shell job's -o list"; else nok "shellcheckrc matches the shell job's -o list"; fi
# githooks-coverage's base and opt-in types must be exactly the extensions the job globs match ("*.ext" and
# "*.{a,b}"); the workflow-path glob is not a type, the Dockerfile job counts as "dockerfile"
globs() { sed -n 's/^ *glob: "\*\.\(.*\)"$/\1/p' "$@" | tr -d '{}' | tr ',' '\n'; }
types() { sed -n "s/^$1='\(.*\)'$/\1/p" "$HERE/../bin/githooks-coverage" | tr ' ' '\n' | sort; }
base=$({
  globs "$HERE/../lefthook.yml"
  if grep -q '^ *- name: dockerfile$' "$HERE/../lefthook.yml"; then echo dockerfile; fi
} | sort)
optin=$(globs "$HERE"/../jobs/*.yml | sort)
cov_base=$(types base)
cov_optin=$(types optin)
if [ -n "$base" ] && [ "$base" = "$cov_base" ]; then ok "coverage base types match lefthook.yml"; else nok "coverage base types match lefthook.yml"; fi
if [ -n "$optin" ] && [ "$optin" = "$cov_optin" ]; then ok "coverage opt-in types match jobs/*.yml"; else nok "coverage opt-in types match jobs/*.yml"; fi
# the dockerfile job's exclude and githooks-coverage's code list name the same extensions
ex=$(sed -n '/^ *- name: dockerfile$/,/^ *run:/s/^ *- "\*\.{\(.*\)}"$/\1/p' "$HERE/../lefthook.yml" | tr ',' '\n' | sort)
code=$(sed -n "s/^code='\(.*\)'$/\1/p" "$HERE/../bin/githooks-coverage" | tr '|' '\n' | sort)
if [ -n "$ex" ] && [ "$ex" = "$code" ]; then ok "coverage code list matches the dockerfile exclude"; else nok "coverage code list matches the dockerfile exclude"; fi
# this repo dogfoods the editorconfig template it ships
if cmp -s "$HERE/../.editorconfig" "$HERE/../configs/editorconfig"; then ok ".editorconfig matches configs/editorconfig"; else nok ".editorconfig matches configs/editorconfig"; fi

# --- githooks-coverage --------------------------------------------------------
# the status a real file gets, not only the type lists above
git init -q "$TMP/cov"
cd "$TMP/cov" || exit 1
cov() { # $1 label, $2 path, $3 expected status prefix, $4 the table row
  mkdir -p "$(dirname "$2")" && : >"$2" && git add "$2"
  row=$(sh "$HERE/../bin/githooks-coverage")
  ext=$(printf '%s\n' "$row" | sed -n "s/^$4  *[0-9]*  *//p")
  case $ext in "$3"*) ok "coverage $1" ;; *) nok "coverage $1 (got '$ext')" ;; esac
}
cov "tf names tofu" m.tf "tofu fmt" tf
cov "tfvars names tofu" sub/v.tfvars "tofu fmt" tfvars
for f in Containerfile sub/Containerfile Containerfile.dev app.Containerfile Dockerfile app.Dockerfile; do
  cov "$f counts as dockerfile" "$f" hadolint dockerfile
done
cov "containerfile.test.ts counts as ts" test/containerfile.test.ts "nothing: add jobs/biome.yml to extends" ts
cov "Dockerfile.md counts as md" docs/Dockerfile.md markdownlint md
cov "scss without the opt-in names the prettier job" a.scss "nothing: add jobs/prettier.yml to extends" scss
cov "ts without the opt-in names the biome job" a.ts "nothing: add jobs/biome.yml to extends" ts
cov "go suggests a tool" a.go "nothing (try golangci-lint)" go
printf 'extends: [".githooks/share/githooks/lefthook.yml", ".githooks/share/githooks/jobs/biome.yml"]\n' >lefthook.yml
cov "ts with the opt-in names biome" b.ts biome ts
cov "scss stays off when only biome is on" b.scss "nothing: add jobs/prettier.yml to extends" scss
sum=$(sh "$HERE/../bin/githooks-coverage" --summary)
case $sum in "githooks-coverage: 2 of "*" file types are not checked: "*) ok "coverage summary counts the unchecked types" ;;
*) nok "coverage summary counts the unchecked types (got '$sum')" ;; esac

# --- githooks-outdated --------------------------------------------------------
# fixture repos for every pin and link state; a local bare repo stands in for the githooks source
OUT="$TMP/githooks-outdated"
JQ=$(command -v jq) || JQ=jq
sed "s#@jq@#$JQ#" "$HERE/../bin/githooks-outdated.in" >"$OUT"
git init -q --bare "$TMP/up.git"
git init -q "$TMP/upw" && cd "$TMP/upw" && git config user.email t@t && git config user.name t
git commit -q --allow-empty -m "feat: one" && OLD=$(git rev-parse HEAD)
git commit -q --allow-empty -m "feat: two" && NEW=$(git rev-parse HEAD)
git push -q "$TMP/up.git" HEAD:main
export NIX_STORE_DIR="$TMP/store"
mkdir -p "$NIX_STORE_DIR/abc-githooks"
NOW=$(date +%s)
lock() { # $1 dir, $2 rev, $3 url
  mkdir -p "$1"
  printf '{"nodes":{"githooks":{"locked":{"rev":"%s","lastModified":%s},"original":{"type":"git","url":"%s"}},"root":{"inputs":{"githooks":"githooks"}}},"root":"root","version":7}\n' \
    "$2" "$NOW" "$3" >"$1/flake.lock"
}
repo() { # $1 name, $2 rev, $3 link target ('' = none), $4 link mtime
  lock "$TMP/scan/$1" "$2" "file://$TMP/up.git"
  : >"$TMP/scan/$1/lefthook.yml"
  if [ -n "$3" ]; then ln -s "$3" "$TMP/scan/$1/.githooks" && touch -h -t "$4" "$TMP/scan/$1/.githooks"; fi
}
repo current "$NEW" "$NIX_STORE_DIR/abc-githooks" 203001010000
repo behind "$OLD" "$NIX_STORE_DIR/abc-githooks" 203001010000
repo missing "$NEW" ""
repo dangling "$NEW" "$NIX_STORE_DIR/gone-githooks" 203001010000
repo foreign "$NEW" ../current/.githooks 203001010000
repo stale "$NEW" "$NIX_STORE_DIR/abc-githooks" 202001010000
lock "$TMP/scan/unused" "$OLD" "file://$TMP/up.git"
mkdir -p "$TMP/scan/other" && printf '{"nodes":{"root":{"inputs":{}}},"root":"root","version":7}\n' >"$TMP/scan/other/flake.lock"
out=$(sh "$OUT" "$TMP/scan")
row() { # $1 repo, $2 expected pin, link and action, space-separated as printed
  got=$(printf '%s\n' "$out" | awk -v r="$1" '$1 == r { $2 = ""; $3 = ""; $1 = ""; print }' | sed 's/^ *//')
  if [ "$got" = "$2" ]; then ok "outdated $1"; else nok "outdated $1 (got '$got')"; fi
}
row current "newest ok -"
row behind "behind ok nix flake update githooks && nix develop"
row missing "newest missing nix develop"
row dangling "newest dangling nix develop"
row foreign "newest foreign nix develop"
row stale "newest stale nix develop"
row unused "behind unused nix flake update githooks"
if printf '%s\n' "$out" | grep -q '^other '; then nok "outdated skips a lock without githooks"; else ok "outdated skips a lock without githooks"; fi
case $(printf '%s\n' "$out" | tail -1) in "githooks-outdated: 6 of 7 repos need an update; newest $(printf '%.7s' "$NEW"), from file://"*)
  ok "outdated summary names the source"
  ;;
*) nok "outdated summary names the source" ;; esac
# no network: the newest pin in the scan wins and the summary says so
sed -i.bak "s#file://$TMP/up.git#file://$TMP/nowhere.git#" "$TMP/scan/behind/flake.lock" "$TMP/scan/current/flake.lock" \
  "$TMP/scan/missing/flake.lock" "$TMP/scan/dangling/flake.lock" "$TMP/scan/foreign/flake.lock" \
  "$TMP/scan/stale/flake.lock" "$TMP/scan/unused/flake.lock"
case $(sh "$OUT" "$TMP/scan" | tail -1) in *"from the newest pin found (offline)") ok "outdated falls back without network" ;;
*) nok "outdated falls back without network" ;; esac
case $(sh "$OUT" --offline "$TMP/scan" | tail -1) in *"from the newest pin found") ok "outdated --offline skips the network" ;;
*) nok "outdated --offline skips the network" ;; esac
unset NIX_STORE_DIR

printf '%s of %s checks passed\n' "$((n - fail))" "$n"
[ "$fail" -eq 0 ]
