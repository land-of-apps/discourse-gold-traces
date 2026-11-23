#!/usr/bin/env bash
# Rebuild the two Discourse branches with the recording setup laid on top and
# compare the committed gold traces and the probe. With RECORD=1, re-record first.
#
# Needs: git, Ruby 3.4 with bundler, Node 22 and pnpm (Discourse's asset build), the
# AppMap CLI (~/.appmap/bin/appmap or on PATH), the AppMap skills (~/.appmap/skills or
# cloned beside this folder), and for RECORD=1 a PostgreSQL 13+ with the vector
# extension and a Redis 6.2+ reachable as PGHOST/PGPORT/PGUSER/PGPASSWORD and REDIS_URL.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${REPO:-$HERE/repo}"
if [ -z "${SKILLS:-}" ]; then
  if [ -d "$HOME/.appmap/skills/appmap-review" ]; then SKILLS="$HOME/.appmap/skills"; else SKILLS="$HERE/../skills"; fi
fi
BASE=ebfb4dcae46472d98d8105f8db8d26337e80dbdf
HEAD_REV=0e4f5ade3cf

if [ ! -d "$SKILLS/appmap-review" ]; then
  git clone --depth 1 https://github.com/getappmap/skills "$SKILLS"
fi
if [ ! -d "$REPO/.git" ]; then
  git clone https://github.com/discourse/discourse "$REPO"
fi

overlay() { # overlay <files/base|files/head> onto the checkout
  (cd "$HERE/$1" && find . -type f -print0) | (cd "$HERE/$1" && cpio -pdmu --quiet "$REPO")
}
ADDED="appmap.yml Gemfile Gemfile.lock .gitignore spec/rails_helper.rb \
  spec/requests/goldtrace_archived_unsubscribe_probe_spec.rb gold_traces"
PROBE=spec/requests/goldtrace_archived_unsubscribe_probe_spec.rb

cd "$REPO"
git fetch -q origin "$BASE" "$HEAD_REV"

git checkout -q -B appmap-base "$BASE"
overlay files/base
git add -A $ADDED
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on BASE"

git checkout -q -B appmap-head "$HEAD_REV"
overlay files/head
git add -A $ADDED
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on HEAD"

M="$SKILLS/appmap-gold-traces/assets/manage.mjs"
export RAILS_ENV=test LOAD_PLUGINS=0

if [ "${RECORD:-0}" = "1" ]; then
  for br in appmap-base appmap-head; do
    git checkout -q "$br"
    bundle install --quiet
    pnpm install --frozen-lockfile >/dev/null
    bin/rake db:create db:migrate >/dev/null
    echo "== $br: the probe, run by rspec (passes on BASE, 1 failure on HEAD)"
    APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false \
      bin/rspec "$PROBE" --order defined || true
    echo "== $br: gold traces, recorded twice and checked for stability"
    node "$M" check --dir gold_traces --record || true
  done
fi

echo "== compare the committed gold traces, BASE against HEAD"
git checkout -q appmap-head
node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-base --head appmap-head --dir gold_traces

echo "== compare the probe recording itself, BASE evidence against HEAD evidence"
P=one-click_unsubscribe_from_a_digest_site_frozen_the_digest_is_still_built_and_its_unsubscribe_URL_still_answers.appmap.json
node "$SKILLS/appmap-review/assets/review.mjs" compare \
  --base-appmap "$HERE/files/base/gold_traces/evidence/probe/$P" \
  --head-appmap "$HERE/files/head/gold_traces/evidence/probe/$P" \
  --name "one-click unsubscribe, site frozen" --base appmap-base --head appmap-head \
  --workspace "${TMPDIR:-/tmp}/appmap-review-probe"

echo "Expected: gold traces 5 changed, 0 SQL, 0 API. Probe: 1 changed, POST /email/unsubscribe/{key} 503 instead of 302."
echo "Interpret with $SKILLS/appmap-review/SKILL.md. The review written from it is $HERE/REVIEW.md."
