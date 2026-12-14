#!/usr/bin/env bash
# Migrations of the git-pinned Decidim engines (vocdoni/decidim) and of decidim-elections-vocdoni
# (vocdoni/decidim-secure_elections) that db/migrate lacks, compared by base name as pin-bump-check.sh
# does. Reads the pinned repositories with git only; never runs their code.
#
# usage: pinned-migrations.sh <Gemfile.lock> <db/migrate dir>
# Prints each missing migration and exits 1 if there is any; `bin/rails decidim:upgrade` copies them.
# Exit 2: bad arguments, or a pinned repository cannot be read.
set -euo pipefail

usage() { echo "usage: $0 <Gemfile.lock> <db/migrate dir>" >&2; exit 2; }
[ $# -eq 2 ] || usage
lock=$1 dir=$2
if [ ! -f "$lock" ] || [ ! -d "$dir" ]; then usage; fi

decidim_remote=https://github.com/vocdoni/decidim.git
gem_remote=https://github.com/vocdoni/decidim-secure_elections.git
name_re='^([0-9]+)_([a-z0-9_]+)(\.[a-z0-9_]+)?\.rb$'

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

revision() { awk -v r="  remote: $1" '$0 == r { f = 1 } f && $1 == "revision:" { print $2; exit }' "$lock"; }

# fetch <remote> <revision> <dir>: the commit's tree, no blobs (partial clone).
fetch() {
  git init -q "$3"
  git -C "$3" remote add origin "$1"
  if ! git -C "$3" fetch -q --depth 1 --filter=blob:none origin "$2" 2> "$work/fetch.err"; then
    echo "cannot fetch $2 from $1: $(head -c 300 "$work/fetch.err")" >&2
    exit 2
  fi
}

have=$(find "$dir" -maxdepth 1 -type f -name '*.rb' -printf '%f\n' | sed -nE "s/$name_re/\\2/p" | sort -u)

# One line per migration at the pins: <scope> <path>
: > "$work/pinned"
rev=$(revision "$decidim_remote")
if [ -n "$rev" ]; then
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || { echo "bad revision for $decidim_remote" >&2; exit 2; }
  engines=$(awk -v r="  remote: $decidim_remote" '
    /^GIT$/ { b = 0 } $0 == r { b = 1 } /^$/ { b = 0 }
    b && /^    decidim-[a-z_]+ \(/ { print $1 }' "$lock" | sort -u)
  fetch "$decidim_remote" "$rev" "$work/decidim"
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    # Each engine's migrations carry its engine name: decidim-core's is plain "decidim".
    scope=${e//-/_}
    [ "$e" = decidim-core ] && scope=decidim
    git -C "$work/decidim" ls-tree --name-only "$rev" "$e/db/migrate/" \
      | while IFS= read -r p; do echo "$scope $p"; done >> "$work/pinned"
  done <<<"$engines"
fi
rev=$(revision "$gem_remote")
if [ -n "$rev" ]; then
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || { echo "bad revision for $gem_remote" >&2; exit 2; }
  fetch "$gem_remote" "$rev" "$work/gem"
  git -C "$work/gem" ls-tree --name-only "$rev" db/migrate/ \
    | while IFS= read -r p; do echo "decidim_elections_vocdoni $p"; done >> "$work/pinned"
fi

missing=0
while read -r scope path; do
  f=${path##*/}
  [[ "$f" =~ $name_re ]] || { echo "unexpected migration name in a pinned repository: $path" >&2; exit 2; }
  if ! grep -qxF "${BASH_REMATCH[2]}" <<<"$have"; then
    echo "missing: ${BASH_REMATCH[2]} ($scope, $path)"
    missing=1
  fi
done < "$work/pinned"
exit "$missing"
