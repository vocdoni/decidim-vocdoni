#!/usr/bin/env bash
# Tests for pinned-migrations.sh. Run: bash ci/pinned-migrations_test.sh
# The GitHub remotes are redirected (url.insteadOf) to local repositories.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script=$here/pinned-migrations.sh
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT

export GIT_CONFIG_GLOBAL=$t/gitconfig GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main
git config --global url."file://$t/decidim".insteadOf https://github.com/vocdoni/decidim.git
git config --global url."file://$t/gem".insteadOf https://github.com/vocdoni/decidim-secure_elections.git

repo() { # $1 = dir; files as "path=content" pairs follow; prints the commit
  local d=$1; shift
  mkdir -p "$d"
  git -C "$d" init -q 2> /dev/null || true
  git -C "$d" config uploadpack.allowFilter true
  git -C "$d" config uploadpack.allowAnySHA1InWant true
  for kv in "$@"; do
    mkdir -p "$d/$(dirname "${kv%%=*}")"
    printf '%b' "${kv#*=}" > "$d/${kv%%=*}"
  done
  git -C "$d" add -A
  git -C "$d" commit -qm c
  git -C "$d" rev-parse HEAD
}

frozen='# frozen_string_literal: true\n\nclass RenameSteps < ActiveRecord::Migration[7.2]\nend\n'
dec1=$(repo "$t/decidim" \
  "decidim-core/db/migrate/20170605140421_add_deleted_fields_to_users.rb=$frozen" \
  "decidim-core/db/migrate/20210309190009_create_active_storage_tables.active_storage.rb=$frozen" \
  "decidim-participatory_processes/db/migrate/20200101000000_create_processes.rb=$frozen" \
  "decidim-generators/lib/x.rb=x")
dec2=$(repo "$t/decidim" \
  "decidim-participatory_processes/db/migrate/20261005124834_rename_participatory_process_steps_to_phases.rb=$frozen" \
  "decidim-core/db/migrate/20261006000000_add_plain.rb=class AddPlain < ActiveRecord::Migration[7.2]\nend\n")
gem1=$(repo "$t/gem" "db/migrate/20261111120001_add_live_results_sync.rb=$frozen")
# shellcheck disable=SC2016 # a literal, hostile-looking file name
bad=$(repo "$t/gem" 'db/migrate/evil$(id).rb=x')

lock() { # $1 = decidim revision, $2 = gem revision
  cat <<EOF
GIT
  remote: https://github.com/vocdoni/decidim-secure_elections.git
  revision: $2
  branch: main
  specs:
    decidim-elections-vocdoni (0.1.0)

GIT
  remote: https://github.com/vocdoni/decidim.git
  revision: $1
  branch: develop
  specs:
    decidim (0.33.0.dev)
    decidim-core (0.33.0.dev)
    decidim-generators (0.33.0.dev)
    decidim-participatory_processes (0.33.0.dev)

BUNDLED WITH
   2.6.9
EOF
}

app() { # fresh app db/migrate holding everything of dec1 and gem1
  rm -rf "$t/app"; mkdir -p "$t/app"
  touch "$t/app/20261106114202_add_deleted_fields_to_users.decidim.rb" \
        "$t/app/20261106114001_create_active_storage_tables.active_storage.rb" \
        "$t/app/20261106114500_create_processes.decidim_participatory_processes.rb" \
        "$t/app/20261116163555_add_live_results_sync.decidim_elections_vocdoni.rb"
}
lock "$dec1" "$gem1" > "$t/old.lock"
lock "$dec2" "$gem1" > "$t/new.lock"
lock "$dec1" "$bad" > "$t/bad.lock"

fails=0
expect() { # $1 = name, $2 = want exit, $3 = want output substring, rest = args
  local name=$1 want=$2 grepfor=$3; shift 3
  local out code
  out=$(bash "$script" "$@" 2>&1); code=$?
  if [ "$code" != "$want" ] || ! grep -qF -- "$grepfor" <<<"$out"; then
    echo "FAIL $name: exit $code (want $want), output:"; while IFS= read -r l; do echo "  $l"; done <<<"$out"
    fails=$((fails + 1))
  else
    echo "ok   $name"
  fi
}

app
expect "all present" 0 "" "$t/old.lock" "$t/app"
expect "new pin lacks two" 1 "missing: rename_participatory_process_steps_to_phases (decidim_participatory_processes" "$t/new.lock" "$t/app"
expect "core scope is decidim" 1 "missing: add_plain (decidim," "$t/new.lock" "$t/app"
touch "$t/app/20261211000000_rename_participatory_process_steps_to_phases.decidim_participatory_processes.rb" \
      "$t/app/20261211000001_add_plain.decidim.rb"
expect "after copying" 0 "" "$t/new.lock" "$t/app"
expect "odd name in a pinned repo" 2 "unexpected migration name" "$t/bad.lock" "$t/app"
expect "bad arguments" 2 "usage" check "$t/old.lock" "$t/app"

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
