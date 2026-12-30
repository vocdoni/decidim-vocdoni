# decidim-vocdoni

How Vocdoni runs Decidim: the production app behind <https://decidim.vocdoni.dev>
(Railway) and the dev instance <https://decidim-dev.vocdoni.net> (z4), both on one
image, `ghcr.io/vocdoni/decidim-vocdoni`.

The app pins two git sources in `Gemfile.lock`:

- [vocdoni/decidim](https://github.com/vocdoni/decidim) `develop`: Decidim plus the
  elections changes Vocdoni proposes upstream;
- [vocdoni/decidim-secure_elections](https://github.com/vocdoni/decidim-secure_elections)
  `main`: the `decidim-elections-vocdoni` module.

| Path | What |
| --- | --- |
| `ci/` | scripts the workflows run, with their tests |
| `docs/` | design and plans of the pipeline |

## Build

A merge to `main` touching the app makes the `Image` workflow push
`ghcr.io/vocdoni/decidim-vocdoni:sha-<12>` and `:develop` (the tag decidim-dev
follows). The image is built from the repository root with `Dockerfile`.

## Pipeline

1. `Pin bump`, dispatched by a watcher on z4 when either branch moves, moves either pin to its branch head: merged by itself
   when the bump is mechanical, otherwise a PR labelled `needs-review`.
2. A merge to `main` touching the app makes `Image` push `sha-<12>` and `:develop`.
3. decidim-dev follows `:develop` within ~2 minutes, with checks and automatic rollback
   (z4 runtime and watcher: `dev/decidim-dev` in vocdoni/vocdoni-infra).
4. `scripts/apply.sh try` in vocdoni/vocdoni-infra deploys the pinned digest to Railway
   (see [railway/decidim-vocdoni](https://github.com/vocdoni/vocdoni-infra/tree/main/railway/decidim-vocdoni)
   in vocdoni/vocdoni-infra for deploying, rollback, variables and crons).
5. When vocdoni-infra tags a promoted commit `vX.Y.Z`, `version-tag.yml` adds that tag to its `sha-<12>` image.
   `GET /version.json` reports the version the deploy set and the image's commit.

## Pin bumps

The `Pin bump` workflow (`pin-bump.yml`) is dispatched by the pin watcher on z4
when either branch moves, and runs by hand from the Actions tab. For the module
(`vocdoni/decidim-secure_elections` `main`) and then for Decidim (`vocdoni/decidim`
`develop`), when the branch head is not the pinned commit, it changes that
`revision:` in `Gemfile.lock`, runs `bundle lock` and Decidim's upgrade step
(`bin/rails decidim:upgrade`: the engines' migrations, the API docs, npm packages)
and opens the PR `Pin <what> to <sha7>` from `bot/gem-bump` or `bot/decidim-bump`.
When the lock diff is that one line, (for Decidim) its npm package manifests did
not change, and the upgrade changed only the API docs and migrations, it builds
the image from the PR branch, runs CI on it and merges when both pass. New
migrations merge too: the PR lists them, CI fails if one lacks its copy, and the
DEV updater restores its database when a deploy fails. Otherwise the PR stays open with the label
`needs-review` and a comment with the reason.

The upgrade runs the pinned code, so it runs in the job without a token and its
diff is applied only if it touches what the upgrade may (`ci/upgrade-patch.sh`).
It overwrites `config/sidekiq.yml` with Decidim's template; the bot keeps ours
(it has the `vocdoni` queue) and lists the template's queues ours lacks. CI fails
on any PR whose pins bring a migration without its copy (`ci/pinned-migrations.sh`).

### Finishing a needs-review bump

Unless the PR says the upgrade failed, the bot branch already has its output:
push whatever else is missing. Run on a
build host with Ruby 3.4.7 and Node 24.18 (not on a laptop):

```bash
# 1. move the lock to the branch head (or edit DECIDIM_REF / VOCDONI_REF first)
bundle lock --update decidim decidim-elections decidim-elections-vocdoni
# 2. Decidim's upgrade step (if the bot could not run it); keep our sidekiq.yml
bin/rails decidim:upgrade decidim_elections_vocdoni:install:migrations
git checkout config/sidekiq.yml
# 3. refresh the npm lockfile against the new Decidim packages
cp -r "$(bundle info --path decidim)/packages" . && npm install && rm -rf packages
```

Commit `Gemfile.lock`, `db/migrate/`, `app/views/static/api/docs/`, `package.json`
and `package-lock.json` in a PR to `main`.

## Deploying

Deploying to Railway is managed by vocdoni/vocdoni-infra: see
[railway/decidim-vocdoni](https://github.com/vocdoni/vocdoni-infra/tree/main/railway/decidim-vocdoni)
for deploying, rollback, variables, crons and the token.

Licensed under the AGPL-3.0, like Decidim (`LICENSE-AGPLv3.txt`).
