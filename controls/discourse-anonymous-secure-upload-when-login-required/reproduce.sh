#!/usr/bin/env bash
# Rebuild the two Discourse branches with the recording setup laid on top and
# compare the committed gold traces. With RECORD=1, re-record on both sides first.
#
# Needs: git, Ruby 3.2 with bundler, Node 20 (Discourse's asset build), the
# AppMap CLI (~/.appmap/bin/appmap or on PATH), and for RECORD=1 a PostgreSQL
# 13+ and a Redis 6.2+ reachable as PGHOST/PGUSER/PGPASSWORD and REDIS_URL.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${REPO:-$HERE/repo}"
SKILLS="${SKILLS:-$HERE/../../skills}"
BASE=50911b25796a49a3f9952730ffc0ac6d0deec036
HEAD_REV=1b288236387fc0a823e4f15f1aea8dde81b49d53

if [ ! -d "$SKILLS/appmap-review" ]; then
  git clone --depth 1 https://github.com/getappmap/skills "$SKILLS"
fi
if [ ! -d "$REPO/.git" ]; then
  git clone https://github.com/discourse/discourse "$REPO"
fi

overlay() { # overlay <files/base|files/head> onto the checkout
  (cd "$HERE/$1" && find . -type f ! -path './gold_traces/evidence/*' -print0) |
    (cd "$HERE/$1" && cpio -pdmu --quiet "$REPO")
}

cd "$REPO"
git fetch -q origin "$BASE" "$HEAD_REV"

git checkout -q -B appmap-base "$BASE"
overlay files/base
git add -A appmap.yml Gemfile Gemfile.lock .gitignore spec/rails_helper.rb \
  spec/requests/goldtrace_secure_uploads_probe_spec.rb gold_traces
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on BASE"

git checkout -q -B appmap-head "$HEAD_REV"
overlay files/head
git add -A appmap.yml Gemfile Gemfile.lock .gitignore spec/rails_helper.rb \
  spec/requests/goldtrace_secure_uploads_probe_spec.rb gold_traces
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid \
  commit -q -m "goldtrace: appmap setup, manifest, baseline and probe on HEAD"

M="$SKILLS/appmap-gold-traces/assets/manage.mjs"
export RAILS_ENV=test LOAD_PLUGINS=0

if [ "${RECORD:-0}" = "1" ]; then
  for br in appmap-base appmap-head; do
    git checkout -q "$br"
    bundle install --quiet
    bin/rake db:create db:migrate >/dev/null
    echo "== $br: the probe, run by rspec (fails on BASE, passes on HEAD)"
    APPMAP=true APPMAP_RECORD_REQUESTS=false \
      bin/rspec spec/requests/goldtrace_secure_uploads_probe_spec.rb --order defined || true
    echo "== $br: gold traces, recorded twice and checked for stability"
    node "$M" check --dir gold_traces --record || true
  done
fi

echo "== compare the committed gold traces, BASE against HEAD"
git checkout -q appmap-head
node "$SKILLS/appmap-review/assets/review.mjs" compare --base appmap-base --head appmap-head --dir gold_traces

echo "== compare the probe recording itself: BASE evidence against the HEAD gold trace"
P=secure_upload_access_by_an_anonymous_visitor_anonymous_visitor_login_required_no_signed_URL_request_is_refused.appmap.json
node "$SKILLS/appmap-review/assets/review.mjs" compare \
  --base-appmap "$HERE/files/base/gold_traces/evidence/base/$P" \
  --head-appmap "gold_traces/baseline/appmaps/rspec/$P" \
  --name "anonymous visitor, login required" --base appmap-base --head appmap-head

echo "Expected: gold traces 0 changed, 3 new. Probe: 1 changed, GET /secure-uploads/*path 403 instead of 302."
echo "Interpret with $SKILLS/appmap-review/SKILL.md. The review written from it is $HERE/REVIEW.md."
