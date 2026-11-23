#!/usr/bin/env bash
# Rebuild the two Discourse branches with the recording setup laid on top and
# compare the committed gold traces and the probe. With RECORD=1, re-record first.
#
# Needs: git, Ruby 3.4 with bundler, Node 22 and pnpm (Discourse's asset build), ImageMagick 7 as magick, the
# AppMap CLI (~/.appmap/bin/appmap or on PATH), the AppMap skills (~/.appmap/skills or
# cloned beside this folder), and for RECORD=1 a PostgreSQL 13+ with the vector
# extension and a Redis 6.2+ reachable as PGHOST/PGPORT/PGUSER/PGPASSWORD and REDIS_URL.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${REPO:-$HERE/repo}"
if [ -z "${SKILLS:-}" ]; then
  if [ -d "$HOME/.appmap/skills/appmap-review" ]; then SKILLS="$HOME/.appmap/skills"; else SKILLS="$HERE/../skills"; fi
fi
BASE=0be6cfbf552e4056589b9b43b873d18d42581d19
HEAD_REV=2b08f13114fd38ce735e715dba106955c01546e2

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
  spec/requests/goldtrace_markdown_whisper_probe_spec.rb gold_traces"
PROBE=spec/requests/goldtrace_markdown_whisper_probe_spec.rb

cd "$REPO"
git fetch -q origin "$BASE" "$HEAD_REV"

git checkout -q -B appmap-md-base "$BASE"
overlay files/base
git add -A $ADDED
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on BASE"

git checkout -q -B appmap-md-head "$HEAD_REV"
overlay files/head
git add -A $ADDED
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on HEAD"

M="$SKILLS/appmap-gold-traces/assets/manage.mjs"
export RAILS_ENV=test LOAD_PLUGINS=0

if [ "${RECORD:-0}" = "1" ]; then
  for br in appmap-md-base appmap-md-head; do
    git checkout -q "$br"
    bundle install --quiet
    pnpm install --frozen-lockfile >/dev/null
    bin/rake db:create db:migrate >/dev/null
    echo "== $br: the probe, run by rspec (0 failures, 3 pending on BASE; 2 failures on HEAD)"
    APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false \
      bin/rspec "$PROBE" --order defined || true
    echo "== $br: gold traces, recorded twice and checked for stability"
    node "$M" check --dir gold_traces --record || true
  done
fi

echo "== compare the committed gold traces, BASE against HEAD"
git checkout -q appmap-md-head
node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-md-base --head appmap-md-head --dir gold_traces

echo "== compare the JSON control, BASE recording against HEAD recording (expected: 0 changed)"
P=Markdown_topic_view_whisper_visibility_as_an_admin_outside_the_whisper_group_shows_the_whisper_in_the_JSON_topic_view_and_the_JSON_post_permalink.appmap.json
node "$SKILLS/appmap-review/assets/review.mjs" compare \
  --base-appmap "$HERE/files/base/gold_traces/evidence/probe/$P" \
  --head-appmap "$HERE/files/head/gold_traces/evidence/probe/$P" \
  --name "JSON control, admin outside the whisper group" --base appmap-md-base --head appmap-md-head \
  --workspace "${TMPDIR:-/tmp}/appmap-review-control"

echo "== the finding is read from the HEAD probe recordings (no Markdown format exists on BASE)"
MD=Markdown_topic_view_whisper_visibility_as_an_admin_outside_the_whisper_group_shows_the_whisper_in_the_Markdown_topic_view.appmap.json
node "$SKILLS/appmap-review/assets/review.mjs" compare \
  --base-appmap "$HERE/files/head/gold_traces/evidence/probe/$P" \
  --head-appmap "$HERE/files/head/gold_traces/evidence/probe/$MD" \
  --name "admin outside the whisper group, JSON view against Markdown view, both HEAD" \
  --base appmap-md-head --head appmap-md-head \
  --workspace "${TMPDIR:-/tmp}/appmap-review-formats"

echo "Expected: gold traces 6 changed, 0 SQL, 0 API. Control: 0 changed. HEAD .md: TopicRenderer#render after a"
echo "group_users miss, one post rendered where .json listed two; see evidence/probe-trace-summary.txt."
echo "Interpret with $SKILLS/appmap-review/SKILL.md. The review written from it is $HERE/REVIEW.md."
