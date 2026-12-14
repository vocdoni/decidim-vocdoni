#!/usr/bin/env bash
# Applies the patch that `bin/rails decidim:upgrade` produced in the pin bump's lock job (untrusted
# input: the pinned code wrote it) to the work tree in the current directory, after checking that it
# only adds or rewrites migrations, regenerates the API docs, edits package.json/package-lock.json or
# config/sidekiq.yml, or deletes public/favicon.ico. Our config/sidekiq.yml is kept; queues that
# Decidim's template adds and ours lacks are reported.
#
# usage: upgrade-patch.sh <patch>
# Exit 0: applied, nothing to review; migrations it added or rewrote are listed on stdout.
# Exit 1: applied, one reason to review per line on stdout.
# Exit 2: not applied (rejected or unreadable), the reason on stdout.
set -euo pipefail

if [ $# -ne 1 ] || [ ! -f "$1" ]; then echo "usage: $0 <patch>" >&2; exit 2; fi
patch=$(realpath "$1")
[ "$(git rev-parse --show-toplevel 2> /dev/null)" = "$PWD" ] || { echo "run from the repository root" >&2; exit 2; }
[ -s "$patch" ] || exit 0

reject() { echo "decidim:upgrade patch not applied: $*"; exit 2; }
mig_re='^db/migrate/[0-9]+_[a-z0-9_]+(\.[a-z0-9_]+)?\.rb$'
docs_re='^app/views/static/api/docs/[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$'

# Only plain-file creations and deletions may show up in the summary: no renames, copies,
# symlinks or mode changes.
summary=$(git apply --summary "$patch" 2> /dev/null) || reject "git apply cannot read it"
created=() deleted=()
while IFS= read -r line; do
  [ -n "$line" ] || continue
  if [[ "$line" =~ ^\ create\ mode\ 100644\ (.+)$ ]]; then created+=("${BASH_REMATCH[1]}")
  elif [[ "$line" =~ ^\ delete\ mode\ 100644\ (.+)$ ]]; then deleted+=("${BASH_REMATCH[1]}")
  else reject "unexpected change: $line"
  fi
done <<<"$summary"
is_in() { local x=$1; shift; local y; for y in "$@"; do [ "$x" = "$y" ] && return 0; done; return 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git apply --numstat -z "$patch" > "$work/numstat" 2> /dev/null || reject "git apply cannot read it"
paths=()
while IFS= read -r -d '' rec; do
  paths+=("${rec#*$'\t'*$'\t'}")
done < "$work/numstat"
[ ${#paths[@]} -gt 0 ] || reject "it lists no files"

reasons=()
notes=()
sidekiq=false
for p in "${paths[@]}"; do
  if [[ "$p" =~ $mig_re ]]; then
    is_in "$p" "${deleted[@]}" && reject "it deletes $p"
    if is_in "$p" "${created[@]}"; then
      notes+=("decidim:upgrade added $p (it runs on deploy)")
    else
      # decidim:upgrade:migrations aligns copies with their source; a migration already run is not run again.
      notes+=("decidim:upgrade rewrote $p to match its source")
    fi
  elif [[ "$p" =~ $docs_re ]]; then
    case "/$p/" in */../* | */./*) reject "unexpected path: $p" ;; esac
  elif [ "$p" = package.json ] || [ "$p" = package-lock.json ]; then
    reasons+=("decidim:upgrade changed $p")
  elif [ "$p" = config/sidekiq.yml ]; then
    is_in "$p" "${deleted[@]}" && reject "it deletes $p"
    sidekiq=true
  elif [ "$p" = public/favicon.ico ]; then
    is_in "$p" "${deleted[@]}" || reject "it writes $p"
  else
    reject "it touches $p"
  fi
done

git apply --check --binary --whitespace=nowarn "$patch" 2> /dev/null || reject "it does not apply to main"
git apply --binary --whitespace=nowarn "$patch"

# decidim:upgrade overwrites config/sidekiq.yml with Decidim's template, dropping our queues.
if [ "$sidekiq" = true ]; then
  queues() { sed -nE 's/^[[:space:]]*-[[:space:]]*\[?[[:space:]]*"?([A-Za-z0-9_]+).*/\1/p' "$1" | sort -u; }
  template=$work/sidekiq.yml
  cp config/sidekiq.yml "$template"
  git checkout -q HEAD -- config/sidekiq.yml
  new=$(comm -23 <(queues "$template") <(queues config/sidekiq.yml) | paste -sd, - | sed 's/,/, /g')
  [ -z "$new" ] || reasons+=("config/sidekiq.yml kept; Decidim's template has queues it lacks: $new")
fi

printf '%s\n' "${reasons[@]}" "${notes[@]}" | sed '/^$/d'
[ ${#reasons[@]} -eq 0 ] || exit 1
