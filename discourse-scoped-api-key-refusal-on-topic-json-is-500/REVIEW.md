# AppMap behavioral review: Discourse, enforce API key path restrictions (#43875)

    BASE   f0612a5043c   the commit before the change
    HEAD   8a02a2cc9d6   "SECURITY: Enforce API key path restrictions (#43875)", 22 Sep 2026
    scope  RouteMatcher (params_allowed?, the new path_params and path_params_from_request),
           ApiKeyScope.scope_mappings and restrictable_parameters, ApiKeyScopeSerializer,
           the admin scope creation endpoint, the plugin scope registration API

## Findings

### 1. A refused API key gets a 500 from the topic JSON view, and a 403 from everything else (low, present on BASE and unchanged by HEAD)

**What the traces show.** Reader: an API key that is not allowed to make the request,
either a granular key scoped to `topics:read` with `topic_id` restricted to one topic
and asked for another, or a key value that does not exist at all.

- `GET /latest.json` with an unknown key: `ApplicationController#guardian` calls
  `current_user`, which raises `Discourse::InvalidAccess`; `rescue_discourse_actions`
  runs, two `with_resolved_locale` calls, and the response is **403** with a JSON error
  body (`files/head/gold_traces/evidence/probe/..._control_refuses_a_topic_list_to_an_unknown_key_with_403.appmap.json`,
  288 events).
- `GET /t/{id}` (HTML) with the scoped key on the wrong topic: `ApiKey#request_allowed?`
  -> `ApiKeyScope#permits?` -> nil, `InvalidAccess`, `rescue_discourse_actions`, **403**
  (`..._refuses_the_other_topic_s_HTML_view_with_403.appmap.json`, 432 events).
- `GET /t/{id}/posts.json` with the scoped key on the wrong topic: same sequence, **403**
  (`..._refuses_the_other_topic_s_posts_with_403_..._query_parameter.appmap.json`).
- `GET /t/{id}.json` with the same scoped key on the same wrong topic:
  `request_allowed?` -> nil, `InvalidAccess`, `rescue_discourse_actions`, and inside it,
  under `with_resolved_locale`, `ApplicationController#guardian` is called again, calls
  `current_user` again, `request_allowed?` returns nil again and `InvalidAccess` is
  raised a second time, out of the rescue handler. Rails runs `rescue_discourse_actions`
  once more for the new exception, the same thing happens, and the response is **500**
  with a 46-byte `application/json` body
  (`..._refuses_the_other_topic_s_JSON_view_with_403_like_every_other_scoped_refusal.appmap.json`,
  980 events, `test_status: failed`). Nine `InvalidAccess` exceptions are recorded in
  one request.
- `GET /t/{id}.json` with an unknown key: the same double raise, **500**
  (`..._refuses_a_topic_s_JSON_view_to_an_unknown_key_with_403.appmap.json`, 642 events).

The BASE recordings of the same seven examples are identical in shape
(`evidence/probe-trace-summary-base.txt` against `evidence/probe-trace-summary-head.txt`;
the single-recording compare of the JSON refusal, BASE against HEAD, is `Traces: 0
changed`, `evidence/compare-probe-json-refusal.log`). The rspec output on both sides is
`7 examples, 2 failures`, both `expected: 403, got: 500`
(`evidence/probe-rspec-base.log`, `evidence/probe-rspec-head.log`).

**Where the second raise comes from.** `rescue_discourse_actions` has a special case for
JSON requests to `topics#show` and `categories#find_by_slug`: it embeds the HTML "page
not found" page in the JSON error (`opts[:extras][:html] = build_not_found_page(...)`).
`build_not_found_page` guards its own `current_user` call with a rescue, but further
down it evaluates `SiteSetting.login_required || !guardian.can_search?`, and
`ApplicationController#guardian` calls `current_user` without one. For a session or an
anonymous request `current_user` is memoized and cannot raise there. For an API key it
is `Auth::DefaultCurrentUserProvider#current_user` running the key lookup again, and the
key is still not allowed, so the 403 handler raises the very error it was handling. Every
other JSON route skips the `extras` branch and answers 403. On a site with
`login_required` on, the short-circuit before `guardian` would make the topic route answer
403 as well; that was not recorded.

**Why it matters.** The topic JSON view is the request an API client makes most. An
integration whose key was revoked, mistyped, or scoped to other topics gets an
`Internal Server Error` there instead of the `403` and the `"The API username or key is
invalid"` message it gets from every other endpoint, so it cannot tell a bad key from an
outage, retries, and each retry is logged on the server as an unhandled exception. No
content is exposed: neither the scoped key nor the unknown key received the topic on
either side. Filed as low: wrong status and error noise on a refusal path, not a
confidentiality or integrity defect.

**Which side.** Present on BASE, unchanged by HEAD. `app/controllers/application_controller.rb`
is byte-identical on the two revisions, and the change under review did not touch the
refusal path; it only changed how `params_allowed?` decides. The probe was written to
test the change (see below) and found this on the way.

**What would close it.** In `build_not_found_page`, use the `@current_user` the method
already resolved with a rescue instead of calling `guardian` (which re-resolves it), or
rescue `Discourse::InvalidAccess` around the `extras` branch in `rescue_discourse_actions`
and fall back to the plain JSON error. The probe's two failing examples are the test.

## The change itself: intended, confirmed by the traces, no bypass found on BASE

The change adds `path_params` to `RouteMatcher` so that an `allowed_parameters`
restriction on a path segment (`topic_id`, `category_id`, `external_id`, ...) is checked
against the route's path parameters only, not against `request.parameters` where a query
string could supply the value.

- Eight gold traces (three `spec/integration/api_keys_spec.rb` examples, four
  `TopicsController` API-key examples including the `category_id` restriction in both
  directions, one admin scope creation) recorded the same on both sides in what they
  assert: `Traces: 1 changed, 0 new, 0 removed. SQL: 0 new queries, 0 removed. API: no
  breaking change.` The one changed trace is the admin scope creation, two added nodes
  from `ApiKeyScope.restrictable_parameters` now including path parameters
  (`evidence/compare-gold-traces.log`).
- `covers` (`evidence/covers-head.log`): `ApiKeyScope#permits?` in 5 of 8 baselines,
  `RouteMatcher#match?` reached, but no baseline runs `params_allowed?` or the new
  `path_params_from_request`. The decision the change rewrote was not exercised by any
  recorded test, so the probe was written.
- Probe, the granular key restricted to one topic, asked for another topic with the
  permitted id in the query string (`?topic_id=<permitted>`): on BASE and on HEAD the
  request is refused, `ApiKeyScope#permits?` -> nil, and the other topic's body is not in
  the response (`..._does_not_reveal_the_other_topic_when_the_permitted_id_is_passed_as_a_query_parameter.appmap.json`,
  both sides). On BASE the refusal comes from the existing rule `return false if
  value.present? && alias_value.present?` (the query `topic_id` and the path `id` are
  both present). So for this route the bypass the commit message guards against was not
  reproducible on BASE; the change is a stricter rule, not a fix for a demonstrated
  hole, and the review has no evidence either way for routes whose restricted parameter
  has no alias. The control, the permitted topic, is 200 on both sides with
  `permits?` -> true.

## Coverage gaps the review leaves open

- `RouteMatcher#params_allowed?`, `#path_params_allowed?` and `#path_params_from_request`
  do not appear as calls in any recording. The agent records `RouteMatcher#match?` and
  the `ApiKeyScope#permits?` return value; the private predicates between them are
  invisible, so the traces show the decision, not which branch made it. The change's own
  `spec/lib/route_matcher_spec.rb` (244 lines) covers those branches as unit tests on HEAD
  only.
- Restricted parameters without an alias (`category_id` on the update scope, `external_id`
  on the read scope) were not probed with a query-string override. That is the case
  where BASE's "both present" rule cannot help and the change is most likely to matter.
- Plugin-registered scopes (`plugins/*/plugin.rb` changed to name `path_params`) were not
  recorded; the review ran with `LOAD_PLUGINS=0`.
- `categories#find_by_slug` JSON, the other route in the `extras` branch, was not probed
  for the 500.

## How this review was produced

BASE and HEAD were set up identically: `appmap` gem in the development/test groups, loaded
from `spec/rails_helper.rb` when `APPMAP=true`, `appmap.yml` recording `app` and `lib`
with the exclusions from the earlier Discourse cases (site settings, themes, CSP, the
preloaded site JSON, locale and SVG helpers, `Auth::DefaultCurrentUserProvider`). The
manifest passes `--order defined`, `LOAD_PLUGINS=0` and `APPMAP_RECORD_REQUESTS=false`.
PostgreSQL 16 with pgvector on port 5433 and Redis 7, both real. The probe is
`spec/requests/goldtrace_api_key_path_scope_probe_spec.rb`, identical on both branches,
seven examples, from the project's own fabricators.

Setup commits: BASE `aaecfe79c0a` (config, manifest, eight baselines) and `01bfba4a8c8`
(probe with its seven recordings). HEAD `7a998e96da4` (config, manifest, eight baselines
re-blessed) and `41d38c717e3` (probe with its seven recordings, two failed, kept as
evidence).

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
