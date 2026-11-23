# AppMap behavioral review: Discourse, native Markdown endpoints for topics and lists (#43843)

    BASE   0be6cfbf552   the commit before the change
    HEAD   2b08f13114f   "FEATURE: Add native Markdown endpoints for topics and lists (#43843)", 21 Sep 2026
    scope  the experimental_markdown_endpoints setting, the .md format on TopicsController#show
           and the list controllers, MarkdownEndpoint::TopicRenderer, ListRenderer,
           ControllerSupport (alternate links), RequestConstraint and VaryMiddleware

## Findings

### 1. The Markdown view of a topic decides who sees whispers by a different rule than every other view (low, introduced by HEAD)

**What the traces show.** Reader: an admin who is not in `whispers_allowed_groups`. Topic:
one regular post and one whisper. `experimental_markdown_endpoints` on.

- `GET /t/{slug}/{id}.json` (HEAD, and the same on BASE): `Topic.visible_post_types`
  returns `[1, 2, 3, 4]`, `Roleable#whisperer?` returns `true` (admins are whisperers by
  definition there), the post stream contains post 2, the whisper, and the permalink
  `GET /t/{slug}/{id}/2.json` answers 200
  (`files/head/gold_traces/evidence/probe/..._shows_the_whisper_in_the_JSON_topic_view_and_the_JSON_post_permalink.appmap.json`,
  8,752 events, identical to the BASE recording in the compare: 0 changed, 0 SQL, 0 API).
- `GET /t/{slug}/{id}.md` (HEAD only): the same `TopicView` is built, `visible_post_types`
  again returns `[1, 2, 3, 4]` and `whisperer?` again returns `true`, so the whisper is
  loaded. Then `MarkdownEndpoint::TopicRenderer#render` runs its own check, one query,
  `SELECT 1 AS one FROM "group_users" WHERE user_id = <admin> AND group_id = <whisper group>`,
  which finds no row, and the whisper is dropped before rendering. The response is 200 with
  `**Posts on this page:** 1` and only the regular post
  (`..._shows_the_whisper_in_the_Markdown_topic_view.appmap.json`, 1,074 events).
- `GET /t/{slug}/{id}/2.md` (HEAD only): same `TopicView`, same `group_users` query,
  `TopicRenderer#render` returns nil and the controller answers 404
  (`..._answers_the_Markdown_permalink_of_the_whisper.appmap.json`, 2,604 events).
- Control, a plain member of the whisper group: the whisper is in both `.json` and `.md`,
  the `group_users` query finds the row
  (`..._as_a_member_of_the_whisper_group_shows_the_whisper_in_both_views.appmap.json`).

`evidence/probe-trace-summary.txt` lists the requests, the two decision functions, the
`group_users` queries and the renderer return value for every recording on both sides.

**Why it matters.** Discourse has one rule for whispers, `Roleable#whisperer?`: admins, and
members of `whispers_allowed_groups`. The HTML page, the JSON API, the RSS feed, the last
valid page calculation and every serializer use it. The Markdown view adds a second rule,
`TopicRenderer#can_see_whispers?`, which is group membership only. So the same admin, with
the same session, gets a topic with two posts from `.json` and a topic with one post from
`.md`, and a post permalink that is 200 in one format and 404 in the other. Anything that
reads the Markdown view on an admin's behalf (the change is aimed at agents and text
clients) is told the whisper does not exist, and a post count that disagrees with the
one the JSON view counted from the same `TopicView`. No content is exposed to anyone the
JSON view would refuse, so this is an inconsistency in the authorization model, not a
leak: it is filed as low.

**Which side.** Introduced by HEAD. BASE has no `.md` format, so the three Markdown
examples of the probe skip there (`4 examples, 0 failures, 3 pending`) and the JSON control
records the same on both sides. This is a feature-only behavior and is not a defect on
BASE. The change's own request spec asserts the behavior on purpose
(`spec/requests/markdown_endpoints_spec.rb`, "filters whispers according to the configured
groups, including for admins"), so it is a deliberate second rule, and the finding is that
it disagrees with the first one, not that it is untested.

**What would close it.** Have `TopicRenderer#visible_posts` filter with
`@guardian.user&.whisperer?` (or drop its own filter and trust the post types `TopicView`
already selected through `Topic.visible_post_types`), and change the spec's admin
expectation to match. If the divergence is intended, the setting description and the
spec should say that Markdown ignores the admin half of `whisperer?`, and the permalink
should not 404 for a post the same user can open in every other format.

## Intended changes confirmed by the traces

The 9-entry baseline (topic show, canonical rendering, viewer-visible post count with
whispers, topic RSS feed, latest list, hidden tags in lists, login-required list, tag
list, category list preload) recorded the same on both sides in what it asserts: 0 SQL
differences, 0 API differences, 0 scanner findings. Six traces changed in shape only:
`MarkdownEndpoint::ControllerSupport#markdown_alternate_link_tag` and
`#markdown_alternate_url` now run in every HTML response of those controllers, and
`MarkdownEndpoint::RequestConstraint#matches?` runs in routing. The flag is off in the
baseline, so the links are not emitted.

## Coverage gaps the review leaves open

- `MarkdownEndpoint::ListRenderer` was reached by no baseline and no probe. Whether the
  Markdown list view agrees with the JSON list on hidden tags, private categories and
  login-required sites was not recorded; its own spec covers some of that on HEAD only.
- `VaryMiddleware` and content negotiation by `Accept: text/markdown` were not recorded.
  The probe used the `.md` extension.
- Whispers were the only post type checked. Hidden posts, deleted posts and small actions
  go through `TopicView` unchanged, and the renderer has no extra filter for them, but no
  recording says so.

## How this review was produced

BASE and HEAD were set up identically: `appmap` gem in the development/test groups, loaded
from `spec/rails_helper.rb` when `APPMAP=true`, `appmap.yml` recording `app` and `lib` with
the exclusions from the archive-mode case plus `lib/js_locale_helper.rb` and
`lib/svg_sprite.rb` (the canonical-render and category traces were 13 to 31 MiB of
`JsLocaleHelper.join_key` and `SvgSprite.prepare_symbol` before that). The manifest passes
`--order defined`, `LOAD_PLUGINS=0` and `APPMAP_RECORD_REQUESTS=false`. PostgreSQL 16 with
pgvector and Redis 7, both real. The probe is
`spec/requests/goldtrace_markdown_whisper_probe_spec.rb`, identical on both branches.

Setup commits: BASE `c4a6b9ccf8a` (config, manifest, nine baselines, probe with its
recordings). HEAD `532801f45df` (the same, six baselines re-blessed, the two failing probe
recordings kept as evidence).

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
