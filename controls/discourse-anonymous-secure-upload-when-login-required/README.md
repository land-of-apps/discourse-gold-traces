# Discourse: a visitor who is not signed in could fetch secure uploads from a login-only forum

<!-- cover:start -->
## At a glance

Discourse can mark uploads as secure and can require login for the whole forum. On BASE, a visitor who was not signed in could still fetch a secure upload attached to a public post on a login-only forum: the check only asked whether the post could be seen, and never whether login was required. This is CVE-2023-49099, in production for about four years; the fix refuses guests. **Security, access control, web requests.** Control case: the defect is on BASE and HEAD fixes it.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `50911b257`): the guardian checks only whether the post is visible; the guest gets a signed URL. The test fails.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `1b2882363`): `handle_secure_upload_request` refuses an anonymous visitor when login is required (`Discourse::InvalidAccess`).

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          control, known defect, HEAD is the fix (CVE-2023-49099); the review found it blind on BASE
    upstream       discourse/discourse
    what it is     Forum and community platform, with uploads that can be marked secure
    stack          Ruby, Rails, PostgreSQL, Redis, RSpec request specs, S3 for uploads
    BASE           50911b257   the commit before the fix
    HEAD           1b2882363   the fix, "SECURITY: Prevent guest users from accessing
                               secure uploads when login required"
    bug shipped    Jan 2020, when post-based access rules for secure media arrived (7c3241188)
    bug fixed      8 Jan 2024 (authored 7 Dec 2023), CVE-2023-49099
    in production  About four years
    taxonomy       CVE-2023-49099, CWE-284 (improper access control)

This is a known-bug control for the [protocol](../../PROTOCOL.md): the fix exists, the
question is whether the protocol finds the defect on BASE without reading the fix. The
review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the fix
would have received. This README records how it was produced, one section per stage.

## What the application does

Discourse is a forum. Files attached to posts are uploads. When the `secure_uploads`
setting is on and the store is S3, an upload is not served from a public bucket URL but
through the application: `GET /secure-uploads/<path>` runs `UploadsController#show_secure`,
which decides whether the caller may have the file and, if so, redirects to a short-lived
signed S3 URL. Which post the upload belongs to is `access_control_post_id`, and the
decision is `guardian.can_see?(post)`. Independently of that, a forum can set
`login_required`, which is meant to hide everything from anyone who is not signed in.

## Stage 1: where the bug is

`handle_secure_upload_request` asked one question for an upload attached to a post: can
this caller see the post? For an anonymous caller `Guardian#can_see?` answers about the
post's own visibility (public topic, public category), and a public post is visible.
Nothing in that path asked whether the site allowed anonymous readers at all, so on a
`login_required` forum an anonymous request for a secure upload on a public post got the
signed URL. HEAD adds one line before the guardian check:

    raise Discourse::InvalidAccess if current_user.nil? && SiteSetting.login_required

This knowledge chose BASE and HEAD and is used again only in stage 6 to judge the result.
Nothing from it went into stage 2.

## Stage 0: prerequisites

Before anything AppMap: Ruby 3.2 and Node 20 installed, `bundle install` and
`yarn install --frozen-lockfile` clean, a real PostgreSQL 16 and Redis 7 (Discourse
refuses Redis below 6.2), `bin/rake db:create db:migrate` on the test database,
`bin/rspec spec/requests/uploads_controller_spec.rb` green (110 examples, 0 failures) with
no mocked endpoints (the S3 client is the project's own `setup_s3` test double, see
"What the stand-ins could not show"), and `bin/rails s` answering `/srv/status` and
`/latest.json` with 200 against the same database. Discourse carries no AppMap
configuration of its own, so the setup below is a fresh one.

## Stage 2: the baseline on BASE

**The project's own tests.** `spec/requests/uploads_controller_spec.rb` has 110 request
examples that drive the real controller over Rack against the real database. The
`show_secure` describe block is the one that exercises the code under review, so the
baseline was drawn from it: ten examples, positive and negative, chosen for the
branches they reach:

- anonymous request, secure uploads on, no post attached: 404
- signed in user, legitimate request: signed URL
- upload not found: 404
- anonymous, upload on a public post: signed URL
- anonymous, upload on a deleted post: 403
- anonymous, upload on a post the guardian refuses: 403
- signed in, no access to the post: 403
- signed in, access to the post: signed URL
- signed in, secure attachment: redirect to the signed URL
- anonymous, secure attachment with `prevent_anons_from_downloading_files` on: 404

The last is the one existing test of a site-wide setting gating anonymous access to a
secure upload. No existing test sets `login_required`.

**Recording depth.** `appmap.yml` records `app` and `lib` in full and lists no gems:
HTTP requests and SQL come from the Rails hooks regardless. Excluded: site settings,
i18n, the global settings providers, the distributed cache, the current-user provider,
themes, content security policy, the preloaded site JSON and its serializers, and view
helpers. Two functions carry the `security.authorization` label from the config,
`Guardian#can_see?` and `UploadsController#handle_secure_upload_request`, so the
decision appears by name in every trace and in the compare. The agent is enabled with
`APPMAP=true` in `spec/rails_helper.rb` (`require "appmap"`, not only
`appmap/rspec`, so the Rails request and SQL hooks load).

**Getting the baseline stable.** The first `check --record` found five of the ten
traces nondeterministic and several over a megabyte. Three causes, all fixed in config
rather than in the tests: the `rack` and `activerecord` gems were listed and their
internals (header reads, attribute reads) varied in count from run to run. The page
shell rendered around a 404 or a sign-in (themes, CSP, site JSON) is cached in Redis, so
which run computed it depended on test order. Discourse also runs examples in random
order, so schema-cache loads landed on a different example each run. The manifest passes
`--order defined` and `APPMAP_RECORD_REQUESTS=false` (with `APPMAP=true` the agent
otherwise writes a request recording next to each test recording). After that, ten of
ten stable, largest 1.9 MiB (the anonymous 404 renders the full error page), smallest
134 KiB. The attachment entry was kept although it covers nothing the legitimate-request
entry does not: it is the other branch of the same handler.

Commits on `appmap-base`: `9fbf5e2d` config, `d40e737a` commands, `ada87e84` gold
baseline.

## Stage 3: apply the change

The three commits cherry-picked onto HEAD without conflict. `check --record` with the
same ten entries: ten examples, 0 failures, all stable. `update --dry-run`: "Would bless
0, seeded 0, unchanged 10 (of 10)". The one-line fix changed nothing any existing test
could see.

## Stage 4: review the drift and the coverage

`appmap-review compare` of the two baselines: 0 changed. `covers --name
handle_secure_upload_request`: 8 of 10 baselines run the changed function. So the
changed symbol is well covered and the compare is still silent, which means the new
line's condition, `current_user.nil? && SiteSetting.login_required`, is true in none of
them. The important behavior the change touched with no test was therefore: an anonymous
visitor asking for a secure upload while the site requires login, with the two controls
that bound it (the same visitor when login is not required, and a member when it is).

## Stage 5: go deep on that area, on both branches

One probe file, `spec/requests/goldtrace_secure_uploads_probe_spec.rb`, identical on both
branches, built from the project's own `setup_s3` and `Fabricate(:upload_s3)` fixtures.
Three examples, each asserting an invariant rather than the current output:

- anonymous visitor, login not required: a signed URL is issued (control, 302)
- anonymous visitor, login required: no signed URL, the request is refused (403)
- member, login required, public post: a signed URL is issued (control, 302)

On BASE: 3 examples, 1 failure, `expected: 403, got: 302`. The recording of the failing
example shows what the request did: `show_secure`, `handle_secure_upload_request`,
`Guardian#can_see?` returning true with no authenticated user, then
`FileStore::S3Store#signed_url_for_path` producing the signed URL and a 302 to it. A gold
trace must come from a passing test, so the three BASE recordings are committed under
`gold_traces/evidence/base/` rather than in the baseline (commit `eab12546`).

On HEAD: 3 examples, 0 failures, stable across two recordings, `update` seeded 3 and
left the 10 unchanged (commit `a0f5ef6f`). The refused trace: `show_secure`,
`handle_secure_upload_request` raising `Discourse::InvalidAccess` before any guardian or
S3 call, 403.

## Stage 6: compare and review

Gold traces, thirteen entries on HEAD against ten on BASE:

    Traces: 0 changed, 3 new, 0 removed.
    SQL: 2 new queries, 0 removed.
    API: no breaking change, 0 other difference(s).
    Scanner findings: 0 new, 0 resolved.

The probe itself, BASE evidence recording against the HEAD gold trace, in the review
helper's single-recording mode:

    Traces: 1 changed.
    changed HTTP server request `GET /secure-uploads/*path` to return 403 instead of 302
    API: BREAKING change found (302 removed, 403 added on GET /secure-uploads/*path)
    labels: security.authorization, mvc.template

The review is [REVIEW.md](REVIEW.md). One finding, high, present on BASE: an anonymous
visitor to a login-only forum is handed a signed URL for a secure upload attached to any
publicly visible post. HEAD fixes it and both controls hold, so the fix is neither too
narrow for this path nor too wide for members. The review also notes two things the
traces show that the source diff does not: the refusal happens before the guardian and
before any S3 call, and the 403 renders the full HTML error page (4,696 events, 1.5 MiB)
where the BASE redirect was 145 KiB.

**Which stage made the bug visible.** Stage 5, and only because stage 4 was read the
right way. The stage 2 baseline covered the changed function eight times and the compare
reported 0 changed, which a reader could take as "nothing to see". The coverage question
turned that around: a changed line inside a well-covered function that no trace reacts to
means its condition is never true in the baseline, so the missing scenario was named from
the condition (anonymous, login required) without reading the fix. The probe written from
that failed on BASE. Under the protocol this is an existing defect on BASE that HEAD
fixes. It is reported as such and not counted as a change introduced by HEAD.

## What the stand-ins could not show

The S3 store is the project's own test double (`setup_s3` stubs the AWS client, the
bucket is named `s3-upload-bucket`, the credential in signed URLs is `some key`). The
signing itself is real code, so a trace shows the signed URL being built, but no request
ever reached S3 and no object was fetched. Whether S3 would have honored the URL is out of
reach. The database and Redis are real. `login_required` was set through
`SiteSetting`, the way the application reads it in production, not through a stub.

## Tool limitations met

- The gold-traces engine seeds only passing tests, so the BASE side of the probe cannot
  be a gold trace. It is committed as evidence next to the baseline, and the review helper's
  `--base-appmap/--head-appmap` mode compares it. The compare of the two baselines alone
  reports the probe as "3 new", which hides the finding.
- The agent's `--order defined`, `APPMAP_RECORD_REQUESTS=false` and the cache-driven
  exclusions above were needed before any trace was stable. The gold-traces skill says
  "record twice" but not what to do with a Rails app whose page shell is cached.
- Function labels in `appmap.yml` need fully qualified names (`Guardian#can_see?`). The
  `class:`/`name:` form the config skill shows for other languages is rejected by the Ruby
  agent ("Malformed fully-qualified function name").
- `appmap query functions` is not a CLI verb. `appmap query find calls --method` is.
- The review helper notes that AppMap CLI 3.203.0 reports a moved block as remove plus
  add, so the probe diff shows 467 added and 39 removed nodes where the true change is
  one raise and one error page.

## What is in this folder

    REVIEW.md          the AppMap behavioral review, findings first, with setup notes at the end
    files/base/        every file the setup added on top of BASE: appmap.yml, Gemfile and
                       Gemfile.lock with the agent, spec/rails_helper.rb, .gitignore, the probe,
                       gold_traces/ with manifest, ten baselines and the three BASE probe
                       recordings under evidence/
    files/head/        the same on top of HEAD, with thirteen baselines
    evidence/          the engine and compare logs from the run that produced the review
    reproduce.sh       rebuilds both branches in ./repo and runs both comparisons

Nothing here is sent to the upstream project. The files only add recording
configuration, one probe spec and gold traces on top of two of its existing commits, in a
local clone.

## Reproduce the review

Needs git, Ruby 3.2 with bundler, Node 20, the AppMap CLI at `~/.appmap/bin/appmap`
(3.201 or newer) or `appmap` on PATH, and the skills from getappmap/skills (the script
clones them next to this folder if absent).

    ./reproduce.sh              rebuild the branches and compare the committed gold traces and the probe
    RECORD=1 ./reproduce.sh     also bundle, migrate, run the probe and re-record on both branches

Re-recording needs PostgreSQL 13 or newer and Redis 6.2 or newer. Set `PGHOST`,
`PGUSER`, `PGPASSWORD` and `REDIS_URL`. The run used a `discourse` superuser role and
Redis 7 in Docker. Expect the probe to print `3 examples, 1 failure` on `appmap-base` and
`3 examples, 0 failures` on `appmap-head`. The engine's `check --record` on `appmap-base`
will report the probe entry as failing, which is the point.

## The commits the setup made

On `appmap-base`:

    9fbf5e2d config: AppMap recording for the Rails app, secure upload decisions labelled
    d40e737a commands: gold-traces manifest with the rspec record command
    ada87e84 chore(gold-traces): establish baseline for secure uploads
    eab12546 test(probe): anonymous secure upload access when login is required, fails on
             this revision, recordings kept as evidence

On `appmap-head`, the first three above cherry-picked, then:

    a0f5ef6f test(probe): anonymous secure upload access when login is required, gold traces seeded

Repositories, commits and CVE numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
