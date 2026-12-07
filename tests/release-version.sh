#!/usr/bin/env bash
# Runs release.yml's "version" step (extracted with yq, so the test runs the real script) against
# throwaway git histories. Usage, from the repo root: bash tests/release-version.sh
set -euo pipefail
script=$(yq '.jobs.release.steps[] | select(.id == "version") | .run' .github/workflows/release.yml)
fail=0

# check <expected version, or "" for no release> <step>...; a step is "tag:vX.Y.Z" or a commit message
check() {
  local want=$1; shift
  local dir out; dir=$(mktemp -d); out=$(mktemp)
  git -C "$dir" init -q
  for step in "$@"; do
    if [[ $step == tag:* ]]; then git -C "$dir" tag "${step#tag:}"
    else git -C "$dir" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$step"; fi
  done
  (cd "$dir" && GITHUB_SHA=$(git rev-parse HEAD) GITHUB_OUTPUT=$out bash -c "$script" >/dev/null)
  local got; got=$(sed -n 's/^version=//p' "$out")
  if [ "$got" = "$want" ]; then echo "ok   ${want:-none}  <- $*"; else echo "FAIL want '${want:-none}' got '${got:-none}' <- $*"; fail=1; fi
  rm -rf "$dir" "$out"
}

check 0.1.0 "chore: init"                                     # first release, whatever the commits
check 0.1.0 "Initial commit" "Feature/x (#1)"                 # non-conventional history too
check ""    "feat: a" tag:v0.1.0 "chore: deps" "docs: readme" # nothing releasable since the tag
check 0.1.1 "feat: a" tag:v0.1.0 "fix: b"
check 0.2.0 "feat: a" tag:v0.1.0 "fix: b" "feat(api): c"     # highest bump wins
check 0.2.0 "feat: a" tag:v0.1.0 "feat!: drop route"          # breaking bumps the minor in 0.x
check 2.0.0 "feat: a" tag:v1.4.2 "refactor(core)!: rename"
check 2.0.0 "feat: a" tag:v1.4.2 "$(printf 'fix: b\n\nBREAKING CHANGE: new config')"
check 1.4.3 "feat: a" tag:v1.4.2 "fix(ui): c"
check ""    "feat: a" tag:v1.4.2 "Merge branch 'x'" "featured: not a type"
exit $fail
