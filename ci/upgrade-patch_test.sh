#!/usr/bin/env bash
# Tests for upgrade-patch.sh. Run: bash ci/upgrade-patch_test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script=$here/upgrade-patch.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export GIT_CONFIG_GLOBAL=$t/gitconfig GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main

ours=':concurrency: 5\n:queues:\n  # ours\n  - [vocdoni, 3]\n  - [mailers, 4]\n  - [default, 2]\n'
r=$t/repo
mkdir -p "$r/db/migrate" "$r/config" "$r/app/views/static" "$r/public"
printf 'class A; end\n' > "$r/db/migrate/20260101000000_a.decidim.rb"
printf '%b' "$ours" > "$r/config/sidekiq.yml"
printf '{"name": "app"}\n' > "$r/package.json"
printf 'gem "decidim"\n' > "$r/Gemfile"
printf 'ico' > "$r/public/favicon.ico"
git -C "$r" init -q && git -C "$r" add -A && git -C "$r" commit -qm base

# mkpatch <name> <commands run in the repo>: the diff those commands make, then a clean tree again.
mkpatch() {
  (cd "$r" && eval "$2")
  git -C "$r" add -A
  git -C "$r" diff --cached --binary > "$t/$1.patch"
  git -C "$r" reset -q --hard
  git -C "$r" clean -qfdx
}
mkpatch empty ':'
mkpatch docs 'mkdir -p app/views/static/api/docs/enum/x && echo "<p>" > app/views/static/api/docs/enum/x/index.html
  printf "\x89PNG\x00\x01" > app/views/static/api/docs/menu.png; git rm -q public/favicon.ico'
mkpatch mig 'printf "# frozen_string_literal: true\n" > db/migrate/20261214000000_rename.decidim_participatory_processes.rb
  printf "{\"name\": \"app\", \"x\": 1}\n" > package.json'
mkpatch sidekiq_new 'printf ":concurrency: 5\n:queues:\n  - [mailers, 4]\n  - [default, 2]\n  - [spam, 1]\n" > config/sidekiq.yml'
mkpatch sidekiq_same 'printf ":concurrency: 5\n:queues:\n  - [mailers, 4]\n  - [default, 2]\n" > config/sidekiq.yml'
mkpatch gemfile 'echo "gem \"x\"" >> Gemfile'
mkpatch oldmig 'echo "# x" >> db/migrate/20260101000000_a.decidim.rb'
mkpatch delmig 'git rm -q db/migrate/20260101000000_a.decidim.rb'
mkpatch symlink 'mkdir -p app/views/static/api/docs && ln -s /etc/passwd app/views/static/api/docs/x'
mkpatch rename 'mkdir -p app/views/static/api/docs && git mv package.json app/views/static/api/docs/p.json'
mkpatch favicon_edit 'printf "other" > public/favicon.ico'
printf 'not a patch\n' > "$t/garbage.patch"

fails=0
# expect <name> <patch> <want exit> <want output substring> [<check run in the repo afterwards>]
expect() {
  local name=$1 p=$2 want=$3 grepfor=$4 after=${5:-true} out code
  out=$(cd "$r" && bash "$script" "$t/$p.patch" 2>&1); code=$?
  if [ "$code" != "$want" ] || ! grep -qF -- "$grepfor" <<<"$out" || ! (cd "$r" && eval "$after"); then
    echo "FAIL $name: exit $code (want $want), output:"; while IFS= read -r l; do echo "  $l"; done <<<"$out"
    fails=$((fails + 1))
  else
    echo "ok   $name"
  fi
  git -C "$r" reset -q --hard; git -C "$r" clean -qfdx
}
# shellcheck disable=SC2016 # evaluated later, in the repository
clean='[ -z "$(git status --porcelain)" ]'

expect "empty patch" empty 0 "" "$clean"
expect "docs and favicon removal" docs 0 "" '[ -f app/views/static/api/docs/enum/x/index.html ] && [ ! -e public/favicon.ico ] &&
  cmp -s app/views/static/api/docs/menu.png <(printf "\x89PNG\x00\x01")'
expect "migration and package.json" mig 1 "added db/migrate/20261214000000_rename.decidim_participatory_processes.rb" \
  'grep -q "\"x\"" package.json'
expect "package.json reported" mig 1 "decidim:upgrade changed package.json"
expect "sidekiq kept, new queue reported" sidekiq_new 1 "queues it lacks: spam" "$clean"
expect "sidekiq kept, nothing new" sidekiq_same 0 "" "$clean"
expect "Gemfile rejected" gemfile 2 "it touches Gemfile" "$clean"
expect "existing migration rewritten" oldmig 0 "rewrote db/migrate/20260101000000_a.decidim.rb" 'grep -q "# x" db/migrate/20260101000000_a.decidim.rb'
expect "migration deletion rejected" delmig 2 "it deletes db/migrate/20260101000000_a.decidim.rb" "$clean"
expect "symlink rejected" symlink 2 "unexpected change" "$clean"
expect "rename rejected" rename 2 "unexpected change" "$clean"
expect "favicon rewrite rejected" favicon_edit 2 "it writes public/favicon.ico" "$clean"
expect "garbage rejected" garbage 2 "not applied" "$clean"

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
