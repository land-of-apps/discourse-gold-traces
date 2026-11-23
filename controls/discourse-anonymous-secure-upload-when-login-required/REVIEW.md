# AppMap Behavioral Review: anonymous access to secure uploads on a login-only forum

**Revisions:** `appmap-head` (1b288236) vs `appmap-base` (50911b25) · **Date:** 2026-09-21 ·
**Commits:** `1b288236` SECURITY: Prevent guest users from accessing secure uploads when login required

> **How this review works.** Thirteen RSpec request examples drive Discourse's
> `UploadsController` over Rack, against a real PostgreSQL and Redis, with the project's own
> S3 test double standing in for the bucket. Each run was recorded (the HTTP request, the
> application functions and SQL it executed, and the response) on the base revision and
> again on the head revision, and the recordings were compared. Timing and data values are
> excluded, so every change reported below is a real difference in what ran. Two caveats.
> Ten of the thirteen are the project's existing tests and are identical on both sides. The
> three others are a probe written for this review. Its central example fails on base, so
> its base recording is kept as evidence rather than as a gold trace, and the two are
> compared directly.

## What the change does

Secure uploads are served through the application: `GET /secure-uploads/<path>` decides
whether the caller may have the file and redirects to a short-lived signed S3 URL. For an
upload attached to a post the decision was `guardian.can_see?(post)`. The change adds one
condition ahead of it in `handle_secure_upload_request`: if there is no signed in user and
the site has `login_required` set, raise `Discourse::InvalidAccess`. Nothing else changes.

## Summary

| Severity | Findings | Action required |
| --- | --- | --- |
| High, existing on base, fixed by head | 1 · On a forum that requires login, a visitor who is not signed in is handed a signed URL for any secure upload attached to a publicly visible post (#1) | None for merge. Note the class of gap: a site-wide setting enforced in one place, and a per-post guardian check that does not know about it |
| Low | 1 · The refusal renders the full HTML error page for a request that only ever answered with a redirect (#2) | Consider `head :forbidden` or the JSON error for this route |

Not merge blocking. The fix does what it says and the recordings show it doing exactly
that and nothing more: the refusal happens before the guardian and before any S3 call,
the two controls (anonymous with login not required, member with login required) are
unchanged, and the ten existing traces are unchanged to the byte in their digests.

## Findings

### 1 · HIGH, existing on base: an anonymous visitor to a login-only forum gets a signed URL for a secure upload

**File:** `app/controllers/uploads_controller.rb`, `handle_secure_upload_request` ·
**Evidence:** probe `anonymous visitor, login required: no signed URL, request is refused`,
base recording `files/base/gold_traces/evidence/base/...request_is_refused.appmap.json`
(302 with a signed URL) against the head gold trace of the same name (403), and the two
controls in the same file, identical in outcome on both revisions.

**Background.** Two settings meet in this handler. `secure_uploads` moves files behind
the application so that a post's visibility governs its attachments. `login_required`
hides the whole forum from anyone not signed in. The handler enforced the first through
`Guardian#can_see?(post)`. For an anonymous caller that guardian answers about the post:
public topic, public category, visible. It does not ask whether an anonymous caller may
read the forum at all. That is enforced elsewhere, by the controller filters that gate page
requests, which this route does not run.

```
anonymous visitor, SiteSetting.login_required = true, upload attached to a public post

  base (recorded, test fails: expected 403, got 302)
  GET /secure-uploads/original/1X/<sha>
    UploadsController#show_secure
      UploadsController#handle_secure_upload_request        [security.authorization]
        Guardian#user                       -> nil
        Upload#access_control_post
        Guardian#can_see?                   -> true         [security.authorization]
          Guardian#is_admin? / is_moderator? / authenticated?  -> nil, nil, nil
      FileStore::S3Store#signed_url_for_path
        FileStore::S3Store#object_from_path -> Aws::S3::Object
        -> https://s3-upload-bucket.s3.us-west-1.amazonaws.com/original/1X/<sha>?...Amz-Signature=...
    302 Location: <that URL>

  head (recorded, test passes)
  GET /secure-uploads/original/1X/<sha>
    UploadsController#show_secure
      UploadsController#handle_secure_upload_request        [security.authorization]
        -> raises Discourse::InvalidAccess
    ApplicationController#rescue_discourse_actions -> renders the 403 page
    403
```

**What is right.** On head the raise is the first thing the handler does for this caller,
so no guardian call, no post load and no S3 client call happen for a request that will be
refused. The two controls prove the condition is the right one: with `login_required`
off the same anonymous request still gets its 302 and signed URL on both revisions, and
with it on, a signed in member still gets the 302 on both revisions. The ten existing
traces, which include an anonymous 404, three anonymous 403s and two signed in outcomes,
did not move.

**What is off, on base.** A forum that has closed itself to visitors still served its
attachments to anyone holding the URL of a secure upload on a public post. The URL is the
upload's SHA path, which appears in cooked posts, in email, and in any place a member has
pasted it, so "holding the URL" is not a high bar. The consequence is the file itself: the
signed URL is a direct S3 download.

**Why the existing tests missed it.** They cover this handler well, eight of ten
baselines run it, but every anonymous example runs with `login_required` off. The one
site-wide setting they do exercise against anonymous access is
`prevent_anons_from_downloading_files`, which the attachment branch checks explicitly.
The general setting had no test on this route, so a change here could only be seen by
writing one. That is what the probe is.

**Fix.** Present in head. For the future, the shape of the gap is worth a line in the
guardian: `login_required` is a property of the site that `Guardian#can_see?` for an
anonymous user does not consult, so every route that decides visibility through the
guardian alone and skips the page-level login filter has the same exposure. A single
`Guardian#anonymous_allowed?` consulted by `can_see?` would close the class rather than
the instance.

### 2 · LOW: the refusal renders the full error page on a redirect-only route

**Evidence:** head gold trace of the probe: 4,696 events, 1.5 MiB, labels
`mvc.template`, against the base recording of the same request at 145 KiB, and the two
control traces at 190 KiB and 514 KiB.

`Discourse::InvalidAccess` is rescued by `ApplicationController#rescue_discourse_actions`,
which for an HTML request renders the themed "access denied" page: it resolves the
locale, loads themes and their fields, color schemes and the SVG sprite, and preloads the
site JSON. Eighteen SQL statements appear in the head trace that the base trace did not
run, against `themes`, `theme_fields`, `theme_settings`, `theme_svg_sprites`,
`color_schemes`, `color_scheme_colors` and the PostgreSQL catalog. The request came from
an image or link, never from a page, and the caller cannot see the page. The existing
anonymous 403s in this controller (deleted post, guardian refusal) raise the same
exception through the same rescue and their traces are of the same size, so this is the
controller's convention rather than something the change introduced. It is
noted because the trace makes the cost visible and a `head :forbidden` on this route would
remove it.

## Coverage of the change

| Changed code | Reached by | Result |
| --- | --- | --- |
| `handle_secure_upload_request`, new raise, condition true | probe: anonymous, login required | changed 302 to 403 |
| same, condition false because a user is signed in | probe: member, login required; 4 existing signed in traces | unchanged |
| same, condition false because login is not required | probe: anonymous, login not required; 4 existing anonymous traces | unchanged |
| `guardian.can_see?` branch below it | 8 existing traces | unchanged |

No changed function is unreached and no reached branch changed outside the intended one.

## Behavioral drift

Gold traces: 0 changed, 3 new (the probe), 0 removed. SQL: 2 new queries on head, both
from the three probe entries, which are the only traces present on one side only. API: no breaking change across the baselines. Probe compared directly: `GET
/secure-uploads/*path` returns 403 instead of 302, which the OpenAPI diff reports as
breaking (a status code removed) and which is the intended change. 467 nodes added and 39
removed, of which one added node is the raise and the rest is the error page in finding
#2. Scanner findings: none on either side.

## Setup notes

This section records how the comparison above was produced. It is not part of the review
a pull request would receive. The case's README tells the same story stage by stage.

**Repository and revisions.** discourse/discourse cloned to
`/home/ubuntu/work/discourse-src`, with worktrees `appmap-base` at `50911b25` (the parent
of the fix) and `appmap-head` at `1b288236`. The fix was authored 7 Dec 2023 and committed
8 Jan 2024. The vulnerable branch of the handler dates from `7c324118`, 16 Jan 2020.

**Commits made.** On `appmap-base`: config `9fbf5e2d`, commands `d40e737a`, gold baseline
`ada87e84`, probe with evidence `eab12546`. On `appmap-head`, after cherry-picking the
first three without conflict: probe with seeded gold traces `a0f5ef6f`. Nothing was
pushed.

**Record command** (the engine's rspec launcher, run from the repository root):

```
bundle exec rspec spec/requests/uploads_controller_spec.rb spec/requests/goldtrace_secure_uploads_probe_spec.rb -e '<the thirteen test names>' --order defined
```

with `RAILS_ENV=test LOAD_PLUGINS=0 APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false`
from the manifest's `record_env`, `APPMAP=true` set by the launcher, and
`PGHOST=localhost PGUSER=discourse PGPASSWORD=discourse` in the environment.

**Recording depth.** `appmap.yml` records `app` and `lib`, with `lib/site_setting*`,
`lib/enum.rb`, `lib/distributed_cache.rb` and `lib/current_user.rb` excluded by path and
these excluded by name: `Discourse::Utils`, `I18n` and its Discourse backends,
`GlobalSetting` and its providers, `SiteSetting`, `SiteSettingExtension`,
`Guardian::AnonymousUser`, `CurrentUser`, `Auth::DefaultCurrentUserProvider`, `Theme`,
`ThemeField`, `ContentSecurityPolicy` and its parts, `DiscourseRedis`, `Site`,
`SiteSerializer`, `ApplicationSerializer`, `ApplicationHelper`,
`CategoryGuardian#can_see_serialized_category?`, `CategoryGuardian#secure_category_ids`,
`ApplicationController#preload_json` and `#store_preloaded`. No gem is listed. Labels
from the config: `Guardian#can_see?` and `UploadsController#handle_secure_upload_request`
as `security.authorization`.

**Manifest entries and baseline sizes** (`gold_traces/manifest.yaml`, `appmap_path`
under `rspec/`, bytes as committed):

| test_name | base bytes | head bytes | stage |
| --- | --- | --- | --- |
| should return 404 for anonymous requests requests | 1720317 | 1720317 | 2 |
| s3 store should return signed url for legitimate request | 987100 | 987100 | 2 |
| when the upload cannot be found from the URL returns a 404 | 764563 | 764563 | 2 |
| when the user is anon should return signed url for public posts | 123202 | 123202 | 2 |
| when the user is anon should return 403 for deleted posts | 406279 | 406279 | 2 |
| when the user is anon when the user does not have access to the post via guardian returns a 403 | 389903 | 389903 | 2 |
| when the user is logged in when the user does not have access to the post via guardian returns a 403 | 412853 | 412853 | 2 |
| when the user is logged in when the user has access to the post via guardian should return signed url for legitimate request | 157131 | 157131 | 2 |
| when the upload is an attachment file redirects to the signed_url_for_path | 426295 | 426295 | 2 |
| prevent_anons_from_downloading_files setting is enabled and the user is anon returns a 404 | 358102 | 358102 | 2 |
| anonymous visitor, login not required: signed URL is issued (control) | 206655 (evidence) | 189587 | 5 |
| anonymous visitor, login required: no signed URL, request is refused | 145549 (evidence, test failed) | 1466249 | 5 |
| member, login required, public post: signed URL is issued (control) | 586219 (evidence) | 513628 | 5 |

The evidence recordings are unsanitized agent output (the committed baselines pass
through the engine's sanitizer). They contain the local checkout path in two `Proc`
inspect strings and the project's fixture values, nothing else.

**Stability.** `check --record` on the final config: ten of ten stable on base, ten of
ten and then thirteen of thirteen on head. Before the config changes described in the
README five entries were nondeterministic. The differences were counts of Rack header
reads and ActiveRecord attribute reads, cache-miss versus cache-hit paths in the page
shell, and schema-cache queries landing on whichever example ran first.

**Services.** PostgreSQL 16 in a container with a `discourse` superuser role, Redis 7.4
in a container (the host's Redis 6.0 was refused by Discourse). Ruby 3.2.x via mise, Node
20 via mise for the asset build, `LOAD_PLUGINS=0` throughout.

**Tool limitations met.** The engine seeds only passing tests, so the base side of the
probe is evidence, not baseline, and the baseline compare reports it as "3 new". The
direct compare of the two recordings is what shows the change. The Ruby agent requires
fully qualified names in `functions[].methods` and rejects the `class:`/`name:` form. The
review helper flagged AppMap CLI 3.203.0 as reporting moved blocks as remove plus add.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
