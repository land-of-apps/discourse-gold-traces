# Discourse: a refused API key gets a 500 from the topic JSON view where every other route says 403

<!-- cover:start -->
## At a glance

Discourse API keys can be limited to certain topics. When a key asks for something it may not see, every route answers 403 Forbidden, except the topic JSON view (`/t/{id}.json`), which answers 500 Internal Server Error. Its error handler checks the key again, the check fails again, and the second refusal escapes the handler. Nothing leaks, but a client sees a server crash instead of 'forbidden', and every refused request is logged as a server error. **Resiliency, web requests, access control.** Novel, low, on BASE and unchanged by HEAD (PR 43875).

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**The HTML view** (HEAD `8a02a2cc9d6`): the key check refuses, `rescue_discourse_actions` handles it once, and the answer is 403.

![sequence-html](diagrams/sequence-html.png)

**The JSON view** (HEAD `8a02a2cc9d6`): the handler checks the key again and raises again from inside itself; Rails retries the handler, the same thing happens, and the answer is 500.

![sequence-json](diagrams/sequence-json.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          novel, latent on BASE and unchanged by HEAD; not fixed upstream when reviewed
    upstream       discourse/discourse
    what it is     Forum and community platform, with an HTTP API driven by admin-issued API keys
                   that can be scoped to actions and restricted to parameter values
    stack          Ruby, Rails 8, PostgreSQL, Redis, RSpec request specs
    BASE           f0612a5043c   the commit before the change
    HEAD           8a02a2cc9d6   the change, "SECURITY: Enforce API key path restrictions (#43875)"
    change merged  22 Sep 2026
    reviewed       22 Sep 2026, still present on upstream main
    taxonomy       present on BASE, unchanged by HEAD, low, error handler re-raises the error it
                   handles on one route (CWE-755, improper handling of exceptional conditions),
                   wrong status and server error noise on a refusal, no exposure

This is a novel-finding case for the [protocol](../PROTOCOL.md): a security change merged
the same day, reviewed blind. The review the PR would have received is in
[REVIEW.md](REVIEW.md): the change itself is confirmed as intended with no behavior drift,
and the probe written to test it found a latent defect next to it. This README records how
it was produced, one section per stage.

## What the application does

A Discourse admin can issue an API key and limit it: to a scope such as `topics:read`, and
within the scope to parameter values, for instance `topic_id` restricted to one topic.
`ApiKey#request_allowed?` runs on every API request; each scope is a `RouteMatcher` that
checks the controller action, the HTTP method, the format, and, through
`params_allowed?`, that any restricted parameter carries an allowed value. When the key is
not allowed, or does not exist, `Auth::DefaultCurrentUserProvider#current_user` raises
`Discourse::InvalidAccess` and `ApplicationController#rescue_discourse_actions` turns that
into a 403 with a JSON error body.

The change under review adds `path_params` to `RouteMatcher`: a restriction on a path
segment (`topic_id`, `category_id`, `external_id`) is now checked against the route's
path parameters only, so a query string cannot supply the value. It touches
`lib/route_matcher.rb`, `app/models/api_key_scope.rb` (scope mappings name their
`path_params`), the scope serializer, the admin scope endpoint, the plugin registration
API and four bundled plugins, with a 244-line unit spec for `RouteMatcher`.

## Stage 1: where the change is

`RouteMatcher#params_allowed?`, rewritten to split ordinary parameters from path
parameters and to read the latter from the recognized route (`path_params_from_request`),
`ApiKeyScope.scope_mappings` and `restrictable_parameters`, `ApiKeyScopeSerializer`,
`Admin::ApiController` scope creation, `Plugin::Instance#add_api_key_scope`. The review
question kept was: does a granular key's path restriction hold on BASE when the permitted
value is supplied in the query string, and does HEAD change what any allowed request does.

## Stage 0: prerequisites

Before anything AppMap, on both revisions: Ruby 3.4.10, Node 22.23.2, pnpm 10.34.5
(`pnpm install --frozen-lockfile --offline` in each worktree, the asset build refused to
start without it), a real PostgreSQL 16 with the `vector` extension on port 5433 and Redis
7, `bin/rake db:create db:migrate` on a fresh test database `discourse_test_apikey`, and
the project's own API key specs green against that database:
`spec/integration/api_keys_spec.rb` and the API-key examples of
`spec/requests/topics_controller_spec.rb` and `spec/requests/admin/api_controller_spec.rb`,
0 failures on both sides. The application start and real request checks were done on the
same machine for the two earlier Discourse cases and were not repeated. The image workers
warn that `oxipng` and `jpegtran` are missing; nothing in this review touches images.

## Stage 2: the baseline on BASE

**The project's own tests.** Eight request examples on the code the change touches: three
from the API key integration spec (a key in headers, "does not allow overloaded requests
to bypass granular API key scopes", parameters on ics routes), four `TopicsController`
API-key examples (change ownership allowed and denied by scope, topic status update
allowed and denied by a `category_id` restriction), and the admin creation of a scope with
allowed parameters. The `category_id` pair is the closest thing on BASE to a
parameter-restriction test.

**Recording depth.** `appmap.yml` records `app` and `lib` with the exclusions from the
earlier Discourse cases (site settings, themes, CSP, the preloaded site JSON, locale and
SVG helpers, `Auth::DefaultCurrentUserProvider`). The agent loads from
`spec/rails_helper.rb` under `APPMAP=true`.

**Getting the baseline stable.** The first `update --record` failed because two
`appmap_path` values written by hand did not match the generated names (the engine
listed the actual files, `TopicsController_change_post_owners_changing_ownership_with_API_key_...`).
Corrected, seeded 8, and `check --record` reported all eight suitable and stable across
two recordings (`evidence/base-check-record.log`).

## Stage 3: apply the change

The same files laid on HEAD. `update --record` re-blessed one changed baseline (the admin
scope creation), `check --record` stable (`evidence/head-check-record.log`).

## Stage 4: review the drift and the coverage

`appmap-review compare` of the two baselines (`evidence/compare-gold-traces.log`):

    Traces: 1 changed, 0 new, 0 removed.
    SQL: 0 new queries, 0 removed.
    API: no breaking change, 0 other difference(s).
    Scanner findings: 0 new, 0 resolved.

The one change is two added `ApiKeyScope.restrictable_parameters` calls in the admin
scope creation, the serializer now listing path parameters. `covers`
(`evidence/covers-head.log`): `ApiKeyScope#permits?` reached by 5 of 8, `scope_mappings` by
6, `rescue_discourse_actions` by 3, and no baseline runs `params_allowed?` or
`path_params_from_request`. The decision the change rewrote was not run by any recorded
test, so the compare being quiet says nothing about it, and the protocol says write the
probe.

Which probe: the commit message says a query parameter should no longer satisfy a path
restriction. The one key that can tell is a `topics:read` key restricted to a single
`topic_id`, asked for a different topic with the permitted id in the query string. A
control (the permitted topic) and the plain refusals (the other topic without any
override, JSON and HTML) were added so the probe would state what a refusal looks like.

## Stage 5: go deep on that area, on both branches

One probe file, `spec/requests/goldtrace_api_key_path_scope_probe_spec.rb`, identical on
both branches, from the project's own fabricators: an admin, two topics with one post
each, a key scoped to `topics:read` with `topic_id` restricted to the first. Seven
examples, each asserting an invariant:

- control: the permitted topic's JSON view is 200 and is that topic
- the other topic's JSON view with `?topic_id=<permitted>` is not 200 and does not contain
  the other topic's body
- the other topic's posts JSON with the same override is 403
- the other topic's JSON view, no override, is 403 like every other scoped refusal
- the other topic's HTML view is 403
- control: `/latest.json` with a key that does not exist is 403
- a topic's JSON view with a key that does not exist is 403

On BASE and on HEAD: `7 examples, 2 failures`, the same two, `expected: 403, got: 500`,
both on `GET /t/{id}.json` (`evidence/probe-rspec-base.log`, `evidence/probe-rspec-head.log`).
The query-string override is refused on both sides, so the bypass the change guards against
was not reproducible on BASE for this route (BASE's existing "value and alias both present"
rule refuses it). Recordings of all fourteen runs are under
`files/{base,head}/gold_traces/evidence/probe/`. The failing ones cannot be gold traces,
so they are kept as evidence.

## Stage 6: compare and review

The JSON refusal, BASE recording against HEAD recording, in the review helper's
single-recording mode (`evidence/compare-probe-json-refusal.log`): `Traces: 0 changed`.
The finding is read from the recordings themselves
(`evidence/probe-trace-summary-head.txt`, and the same shape in `-base.txt`): on
`GET /t/{id}.json` the key is refused, `Discourse::InvalidAccess` is raised,
`rescue_discourse_actions` runs, and inside it `ApplicationController#guardian` resolves
the current user again, `ApiKey#request_allowed?` returns nil again, and `InvalidAccess`
is raised out of the 403 handler; Rails runs the handler once more, it raises once more,
and the response is 500 with a 46-byte JSON body. On `GET /t/{id}` (HTML),
`GET /t/{id}/posts.json` and `GET /latest.json` the handler runs once and answers 403.
The difference is the `topics#show` JSON special case in `rescue_discourse_actions` that
embeds the HTML not-found page, whose `build_not_found_page` calls `guardian` unguarded.
The review is [REVIEW.md](REVIEW.md): one finding, low, present on BASE and unchanged by
HEAD, plus the confirmation that the change itself drifts nothing the eight baselines and
seven probes observe.

**Which stage made it visible.** Stage 4's `covers` said the rewritten decision was
unreached, stage 5's probe was written for the change, and the probe's plain refusal
examples, added only to state what a refusal looks like, failed on both sides. A reviewer
reading the diff would not see it: `application_controller.rb` is byte-identical on the
two revisions. The traces make the mechanism concrete: nine `InvalidAccess` exceptions in
one request, two `rescue_discourse_actions` calls, a `guardian` call under each. Under the
protocol this is a latent defect on BASE, not introduced or fixed by HEAD.

## What the stand-ins could not show

Nothing is mocked. Database, Redis, the key lookup, guardian and the error handler are the
real ones under RSpec request specs, with `show_exceptions = :all` as in production, so
the 500 is the response a client gets. What is not shown is a client: how an integration
treats an `Internal Server Error` on a refused key, and how many such errors a site's logs
carry. `login_required` was off; with it on, the source suggests the topic route would
answer 403 too, and that was not recorded.

## Tool limitations met

- `covers` cannot see `RouteMatcher#params_allowed?`, `path_params_allowed?` or
  `path_params_from_request` on either side: the agent records `RouteMatcher#match?` and
  the `ApiKeyScope#permits?` return value and none of the private predicates between
  them. The change's central logic is a unit-test question in the traces; only its
  outcome is observable.
- The review helper's manifest entries need `appmap_path` values that match the
  generated names exactly; a hand-written name fails the whole `update --record` with a
  list of actual files, and the names are long.
- The AppMap CLI 3.203.0 reports a moved block as removed plus added; the compare printed
  a note that 3.204.0 or later reports a move.
- A request spec that fails still produces a full recording with `test_status: failed`,
  which is what made the 500 readable; the gold-traces engine correctly refuses to bless
  it, so failing probes live under `evidence/`.

## What is in this folder

    REVIEW.md          the AppMap behavioral review, findings first, with setup notes at the end
    files/base/        every file the setup added on top of BASE: appmap.yml, Gemfile and
                       Gemfile.lock with the agent, spec/rails_helper.rb, .gitignore, the probe,
                       gold_traces/ with manifest, eight baselines and the seven BASE probe
                       recordings under evidence/probe/
    files/head/        the same on top of HEAD, with the HEAD probe recordings (two failed)
    evidence/          engine and compare logs, covers output, rspec output for the probe on
                       both sides, the single-recording compare of the JSON refusal, the change
                       report, and probe-trace-summary-{base,head}.txt with the request, the
                       authorization calls, the exceptions and the status of every probe recording
    reproduce.sh       rebuilds both branches in ./repo and runs the compares

Nothing here is sent to the upstream project. The files only add recording configuration,
one probe spec and gold traces on top of two of its existing commits, in a local clone.

## Reproduce the review

Needs git, Ruby 3.4 with bundler, Node 22 and pnpm, the AppMap CLI at
`~/.appmap/bin/appmap` (3.201 or newer) or `appmap` on PATH, and the skills release at
`~/.appmap/skills` (the script clones getappmap/skills next to this folder if neither is
present).

    ./reproduce.sh              rebuild the branches and compare the committed gold traces and the probe
    RECORD=1 ./reproduce.sh     also bundle, migrate, run the probe and re-record on both branches

Re-recording needs PostgreSQL 13 or newer with the `vector` extension (the
`pgvector/pgvector:pg16` image works), Redis 6.2 or newer, and ImageMagick 7 as `magick` on
PATH. Set `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD` and `REDIS_URL`. Expect the probe to
print `7 examples, 2 failures` on both branches, both `expected: 403, got: 500`.

## The commits the setup made

On `appmap-apikey-base`:

    aaecfe79c0a goldtrace: api key scope baseline (8 traces)
    01bfba4a8c8 goldtrace: appmap setup, manifest, baseline and api key probe on BASE

On `appmap-apikey-head`:

    7a998e96da4 goldtrace: api key scope baseline recorded on HEAD
    41d38c717e3 goldtrace: appmap setup, manifest, baseline and api key probe on HEAD

Repositories and commits are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
