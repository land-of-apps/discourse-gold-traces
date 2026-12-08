# Discourse: the Markdown view of a topic hides whispers from admins the JSON view shows them

<!-- cover:start -->
## At a glance

Discourse whispers are staff-only posts inside a topic. PR 43843 added Markdown versions of topic pages (`/t/…/123.md`). The Markdown view decides who may see whispers by its own rule (membership of the whisper group), while every other view treats admins as whisperers. So an admin outside that group sees the whisper in the normal and JSON views, but it is silently missing from the Markdown view, and its Markdown permalink answers 404. Nobody sees more than they should; admins see less. **Access control, web requests, SQL.** Novel, low, introduced by HEAD.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**The JSON view** (HEAD `2b08f13114f`): `visible_post_types` and `whisperer?` let the admin see the whisper; the post stream has both posts.

![sequence-json](diagrams/sequence-json.png)

**The Markdown view** (HEAD `2b08f13114f`): the same checks pass, then `TopicRenderer#render` queries `group_users`, finds no row, and drops the whisper.

![sequence-markdown](diagrams/sequence-markdown.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          novel, HEAD introduced it; not fixed upstream when reviewed
    upstream       discourse/discourse
    what it is     Forum and community platform, with whispers (staff-only replies inside a topic)
    stack          Ruby, Rails 8, PostgreSQL, Redis, RSpec request specs
    BASE           0be6cfbf552   the commit before the change
    HEAD           2b08f13114f   the change, "FEATURE: Add native Markdown endpoints for topics
                                 and lists (#43843)"
    change merged  21 Sep 2026
    reviewed       21 Sep 2026, still present on upstream main
    taxonomy       introduced by HEAD, low, two authorization rules for one resource
                   (CWE-1220-adjacent, insufficient granularity of access control), no exposure

This is a novel-finding case for the [protocol](../PROTOCOL.md): a change merged the same
day, reviewed blind, with no known bug to look for. The review the PR would have received
is in [REVIEW.md](REVIEW.md). This README records how it was produced, one section per
stage.

## What the application does

A Discourse topic is a list of posts. Some posts are whispers: replies that only staff
should see, marked with `post_type = 4`. Who counts as staff for that purpose is one
method, `Roleable#whisperer?`: admins, and members of the groups named in the
`whispers_allowed_groups` setting. `Topic.visible_post_types(viewer)` adds the whisper type
to the list of post types a `TopicView` loads when `viewer.whisperer?` is true, and every
representation of the topic (the HTML page, `/t/{slug}/{id}.json`, the RSS feed, the
"last valid page" computation) is built from that `TopicView`.

The change under review adds a Markdown representation of the same resources for agents
and text clients, behind the `experimental_markdown_endpoints` setting: `/t/{slug}/{id}.md`
and `/t/{slug}/{id}/{post_number}.md` for topics and posts, `.md` on the topic lists, plus
`<link rel="alternate" type="text/markdown">` in the HTML head, a request constraint for
`Accept: text/markdown`, and a `Vary` middleware.

## Stage 1: where the change is

`lib/markdown_endpoint/topic_renderer.rb` and `list_renderer.rb` (the two renderers),
`lib/markdown_endpoint/controller_support.rb` (the alternate link and `render_markdown`),
`request_constraint.rb` and `vary_middleware.rb`, the `format.md` branches in
`TopicsController#show`, `ListController`, `TagsController` and `CategoriesController`,
the route constraints in `config/routes.rb`, the new setting, and one request spec,
`spec/requests/markdown_endpoints_spec.rb` (38 examples). The renderer takes the
controller's `@topic_view` and `guardian`, so the question the review kept was whether it
shows a reader exactly the posts the `TopicView` was built to show them.

## Stage 0: prerequisites

Before anything AppMap, on HEAD: Ruby 3.4.10, Node 22.23.2, pnpm 10.34.5 (`pnpm install
--frozen-lockfile` was needed on the HEAD worktree first: the asset build refused to start
without `node_modules/.pnpm/lock.yaml`), a real PostgreSQL 16 with the `vector` extension
and Redis 7, `bin/rake db:create db:migrate` on a fresh test database, and the change's
own request spec green against that database. The first run of that spec had nine
failures on `magick`: Discourse calls ImageMagick 7's binary and the machine had only
`/usr/bin/convert` (version 6). An ImageMagick 7 AppImage under `/usr/local/lib/magick`
with `/usr/local/bin/magick` linked to its `AppRun` fixed it, `38 examples, 0 failures`.
`bin/rails s` answers `/srv/status` and `/latest.json` with 200
(`evidence/stage0-head.log`). The BASE worktree shares the Ruby, Node and database setup
from the two earlier Discourse cases.

## Stage 2: the baseline on BASE

**The project's own tests.** Nine request examples on the controllers the change adds a
format to: `TopicsController#show` (a topic, canonical rendering, the viewer-visible post
count with whispers), the topic RSS feed, `ListController#index` (latest, hidden tags,
login required), `TagsController#show`, `CategoriesController#index` preload. The third is
the closest thing on BASE to a whisper test, and it is what later made the control side of
the probe easy to trust: it runs `Roleable#whisperer?` and `Topic.visible_post_types`.

**Recording depth.** `appmap.yml` records `app` and `lib` with the exclusions from the
archive-mode case (emoji, upcoming changes, site settings, the cached page shell, themes,
CSP, serializers of the preloaded site JSON). The agent loads from `spec/rails_helper.rb`
under `APPMAP=true`.

**Getting the baseline stable.** The first `update --record` failed with `The "path"
argument must be of type string` because the manifest entries had no `appmap_path`, so
the nine paths were written in by hand from `tmp/appmap/rspec`. The first recordings were
13.6 MiB (canonical render) to 31.5 MiB (category preload): 6,736 `JsLocaleHelper.join_key`,
6,702 `JsLocaleHelper.strip_out_message_formats!` and 2,086 `SvgSprite.prepare_symbol`
calls per trace. Excluding `lib/js_locale_helper.rb` and `lib/svg_sprite.rb` by path and
`JsLocaleHelper`, `SvgSprite` by name brought the largest to 4.0 MiB, and `check --record`
reported all nine suitable and stable across two recordings
(`evidence/base-check-record.log`). Blessed: seeded 9.

## Stage 3: apply the change

The same files laid on HEAD. `update --record` blessed six changed baselines and left
three unchanged, `check --record` stable (`evidence/head-update-record.log`,
`evidence/head-check-record.log`).

## Stage 4: review the drift and the coverage

`appmap-review compare` of the two baselines (`evidence/compare-gold-traces.log`):

    Traces: 6 changed, 0 new, 0 removed.
    SQL: 0 new queries, 0 removed.
    API: no breaking change, 0 other difference(s).
    Scanner findings: 0 new, 0 resolved.

The six changes are one to sixteen added nodes each: `ControllerSupport#markdown_alternate_link_tag`
and `#markdown_alternate_url` in every HTML response, `RequestConstraint#matches?` in
routing, with the flag off so nothing is emitted. `covers` (`evidence/covers-head.log`):
`TopicRenderer` and `ListRenderer` reached by no baseline, `whisperer?` and
`visible_post_types` by four and six. The changed rendering code was not run by any
recorded test, so the compare being quiet means nothing about it, and the protocol says
write the probe.

Which probe: the renderer receives a `TopicView` that already applied the visibility rules
and then, reading its source, applies one more of its own for whispers,
`can_see_whispers?`, a `group_users` membership query. `Roleable#whisperer?`, the rule the
`TopicView` used, says admins see whispers without any group. The one reader who could
tell the two rules apart is an admin outside the configured group.

## Stage 5: go deep on that area, on both branches

One probe file, `spec/requests/goldtrace_markdown_whisper_probe_spec.rb`, identical on
both branches, from the project's own fabricators: an admin, a group named in
`whispers_allowed_groups` with one plain member, a topic with one regular post and one
whisper. The Markdown examples skip on a revision without the setting, so the same file
runs on BASE as the control. Four examples, each asserting an invariant:

- admin: the JSON topic view lists the whisper and the JSON permalink of the whisper is 200
  (control, runs on both sides)
- admin: the Markdown topic view shows both posts and says `Posts on this page: 2`
- admin: the Markdown permalink of the whisper is 200
- group member: the whisper is in both the JSON and the Markdown view (control)

On BASE: `4 examples, 0 failures, 3 pending` (`evidence/probe-rspec-base.log`). On HEAD:
`4 examples, 2 failures`: `Posts on this page: 1` with only the regular post, and
`expected: 200, got: 404` on the permalink (`evidence/probe-rspec-head.log`). The group
member passes on HEAD, so the filter is group membership and nothing else. Recordings of
all eight runs are under `files/{base,head}/gold_traces/evidence/probe/` (the two BASE
Markdown examples are empty recordings of a skipped example). The failing ones cannot be
gold traces, so they are kept as evidence.

## Stage 6: compare and review

The JSON control, BASE recording against HEAD recording, in the review helper's
single-recording mode (`evidence/compare-json-control.log`): `Traces: 0 changed, SQL: 0
new, API: no difference`. The change did not touch what the JSON view shows an admin.

The Markdown side has no BASE recording to compare against, so the finding is read from
the HEAD recordings themselves (`evidence/probe-trace-summary.txt`): in `GET /t/.../213.md`
the `TopicView` calls `Topic.visible_post_types` -> `[1, 2, 3, 4]` and `Roleable#whisperer?`
-> `true`, so the whisper is loaded, then `MarkdownEndpoint::TopicRenderer#render` runs
`SELECT 1 AS one FROM "group_users" WHERE user_id = <admin> AND group_id = <group>`, gets
no row, and renders one post. In `GET /t/.../213/2.md` the same sequence ends with `render`
returning nil and a 404. An admin-only diff of the two HEAD recordings, JSON view against
Markdown view, is in `evidence/json-vs-markdown-head-diff.txt` for the shape of the two
requests side by side. The review is [REVIEW.md](REVIEW.md): one finding, low, introduced
by HEAD, a second whisper rule that disagrees with the one the rest of the application
uses, with the permalink 404 as its sharpest edge.

**Which stage made it visible.** Stage 4's `covers` on the renderer, then a source reading
of the one filter the renderer applies on top of the `TopicView`, then stage 5's probe
with the one reader the two rules classify differently. The change's own spec asserts
this behavior for admins on purpose, so a reviewer reading the tests would see it as
intended. The traces make the disagreement concrete: `whisperer?` true and a `group_users`
miss in the same request. Under the protocol this is a change introduced by HEAD, not a
defect on BASE: BASE has no Markdown format and the control is unchanged.

## What the stand-ins could not show

Nothing is mocked. Database, Redis, guardian, settings and the renderer are the real ones
under RSpec request specs. What is not shown is the client: whether an agent reading the
Markdown view on an admin's behalf would act on the missing post or the 404. Content
negotiation by `Accept: text/markdown` was not exercised, only the `.md` extension.

## Tool limitations met

- `covers` reports "no baseline runs a code object matching 'TopicRenderer'" for both an
  uncovered class and a class that does not exist on that revision. On BASE the two are
  indistinguishable without the source.
- The review helper compares two recordings, so a feature that exists on one side only
  has no compare output. The finding had to be read from the HEAD recording and stated
  against the JSON control rather than produced by the diff.
- The gold-traces engine's `update --record` without `appmap_path` in each entry fails
  with a Node path error rather than a message naming the missing field.
- `TopicRenderer#can_see_whispers?` does not appear as a call in the recording, only its
  SQL does. The gem records the `render` call and the query, and the private predicate
  between them is not in the trace.
- A skipped RSpec example still produces a recording file: 997 bytes, zero events, with
  `test_status: failed`. Two of the eight probe recordings are of that kind.

## What is in this folder

    REVIEW.md          the AppMap behavioral review, findings first, with setup notes at the end
    files/base/        every file the setup added on top of BASE: appmap.yml, Gemfile and
                       Gemfile.lock with the agent, spec/rails_helper.rb, .gitignore, the probe,
                       gold_traces/ with manifest, nine baselines and the four BASE probe
                       recordings under evidence/probe/
    files/head/        the same on top of HEAD, with the HEAD probe recordings (two failed)
    evidence/          stage 0 log, engine and compare logs, covers output, rspec output for the
                       probe on both sides, the JSON control compare, the JSON against Markdown
                       diff on HEAD, and probe-trace-summary.txt with the decision calls and
                       queries of every probe recording
    reproduce.sh       rebuilds both branches in ./repo and runs the compares

Nothing here is sent to the upstream project. The files only add recording configuration,
one probe spec and gold traces on top of two of its existing commits, in a local clone.

## Reproduce the review

Needs git, Ruby 3.4 with bundler, Node 22 and pnpm, the AppMap CLI at
`~/.appmap/bin/appmap` (3.201 or newer) or `appmap` on PATH, and the skills release at
`~/.appmap/skills` (the script clones getappmap/skills next to this folder if neither is
present).

    ./reproduce.sh              rebuild the branches and compare the committed gold traces and the control
    RECORD=1 ./reproduce.sh     also bundle, migrate, run the probe and re-record on both branches

Re-recording needs PostgreSQL 13 or newer with the `vector` extension (the
`pgvector/pgvector:pg16` image works), Redis 6.2 or newer, and ImageMagick 7 as `magick` on
PATH. Set `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD` and `REDIS_URL`. Expect the probe to
print `4 examples, 0 failures, 3 pending` on `appmap-md-base` and `4 examples, 2 failures`
on `appmap-md-head`.

## The commits the setup made

On `appmap-md-base`:

    c4a6b9ccf8a goldtrace: appmap setup, manifest, baseline and whisper probe on BASE

On `appmap-md-head`:

    532801f45df goldtrace: appmap setup, manifest, baseline and whisper probe on HEAD

Repositories and commits are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
