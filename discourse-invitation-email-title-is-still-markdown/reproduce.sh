#!/usr/bin/env bash
# Chain for this case on a rigged Discourse checkout ($REPO with branch appmap-invite-head at 67bc74d0d83 plus the AppMap
# config commit): the claim spec on HEAD (expected to fail on the Markdown link and image examples), the local fix applied
# on a branch of HEAD, the claim spec again (expected to pass), and with RECORD=1 the fix traces recorded twice, sanitized,
# cookies redacted, indexed, event counts compared, and the tree printed. AGENT=0 runs the claim spec with the AppMap gem
# disabled. BASE=1 first runs the spec on BASE d4296c5ecf2 (branch appmap-invite-base), where all three examples fail
# (the HTML one is the PR's own fix). Rig recipe is in README.md.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export REPO="${REPO:-$HERE/repo}"
CLAIM=spec/gold_traces/invitation_email_title_markdown_gold_trace_spec.rb
AGENT="${AGENT:-1}"
cd "$REPO"
export RAILS_ENV=test LOAD_PLUGINS=0
export PATH="$HOME/.appmap/bin:$PATH"
record_env=(APPMAP=false)
[ "$AGENT" = 1 ] && record_env=(APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false)
run_claim() { rm -rf tmp/appmap; env "${record_env[@]}" bin/rspec "$CLAIM" --order defined 2>&1 | grep -E "Failure/Error|expected|examples," || true; }

if [ "${BASE:-0}" = "1" ]; then
  echo "== 0: the probe on BASE (d4296c5ecf2): expected 3 of 3 to fail (HTML image survives: the PR's own fix; Markdown link; Markdown image)"
  git checkout -q appmap-invite-base; mkdir -p spec/gold_traces; cp "$HERE/files/fix/$CLAIM" "$CLAIM"; run_claim; rm -f "$CLAIM"
fi

git checkout -q appmap-invite-head
echo "== 1: claim spec on HEAD ($(git rev-parse --short HEAD)), expected to FAIL on the Markdown link and Markdown image examples"
mkdir -p spec/gold_traces; cp "$HERE/files/fix/$CLAIM" "$CLAIM"; run_claim

echo "== 2: the local fix on branch appmap-invite-fix (files/fix/fix.patch), claim spec expected to PASS"
git checkout -q -B appmap-invite-fix appmap-invite-head
git apply "$HERE/files/fix/fix.patch"
git add app/mailers/user_notifications.rb "$CLAIM"
git -c user.name=goldtrace -c user.email=goldtrace@example.invalid commit -q -m "goldtrace: local fix and claim spec (not for upstream)"
run_claim
echo "== 2b: the PR's own specs and the other invitation specs on the fix"
env APPMAP=false bin/rspec spec/mailers/user_notifications_spec.rb -e invit 2>&1 | grep -E "examples," || true

if [ "${RECORD:-0}" = "1" ]; then
  echo "== 3: fix traces, recorded twice, sanitized, redacted, indexed, event counts compared"
  for run in fix fix2; do
    rm -rf tmp/appmap "tmp/goldtrace-$run"; env APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false bin/rspec "$CLAIM" --order defined >/dev/null 2>&1 || true
    mkdir -p "tmp/goldtrace-$run"; (cd tmp/appmap/rspec && appmap sanitize --output-dir "$REPO/tmp/goldtrace-$run" *.appmap.json >/dev/null)
    python3 "$HERE/files/redact_cookies.py" tmp/goldtrace-$run/*.appmap.json >/dev/null   # array set-cookie values survive appmap sanitize (getappmap/appmap-js#2404)
    appmap index --appmap-dir "tmp/goldtrace-$run" >/dev/null 2>&1
    for f in tmp/goldtrace-$run/*.appmap.json; do python3 -c 'import json,sys; print(sys.argv[2], len(json.load(open(sys.argv[1]))["events"]), sys.argv[1].rsplit("/",1)[1][:60])' "$f" "$run"; done
  done
  python3 "$HERE/files/fixtree.py" 'UserNotifications#(user_invited|notification_email|send_notification_email)|PrettyText\.(cook|markdown)|Email::Renderer#|Emoji\.gsub_emoji' 'FROM "topics" WHERE' tmp/goldtrace-fix/*.appmap.json
fi

echo 'Expected: step 1 fails 2 of 3: "expected [...] not to include \"https://evil.example/login\"" and "expected [...] not to include \"https://evil.example/open.gif\""; step 2 passes 3 examples, 0 failures and step 2b passes every invitation spec; the fix-run event counts match between the two recordings.'
echo "The committed run of this script's outputs is in $HERE/files/evidence."
