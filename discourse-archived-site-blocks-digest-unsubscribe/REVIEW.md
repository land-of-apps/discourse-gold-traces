# AppMap behavioral review: Discourse, archive mode for frozen sites (#42934)

    BASE   ebfb4dcae46   the commit before the change
    HEAD   0e4f5ade3cf   "FEATURE: Add archive mode for frozen sites with login (#42934)", 14 Sep 2026
    scope  the site_archived setting, ArchivedSiteMixin#block_if_archived on every controller,
           the allowlists, and the raises added to PostCreator, InviteRedeemer,
           DiscourseConnect and User::Action::CreateFromVerifiedEmail

## Findings

### 1. A frozen site keeps sending digest emails whose unsubscribe link no longer works (medium, introduced by HEAD)

**What the traces show.** With `site_archived = true`:

- `Jobs::EnqueueDigestEmails#execute` still selects the member and enqueues
  `Jobs::UserEmail(type: :digest)` for them
  (`files/head/gold_traces/evidence/probe/..._the_digest_job_still_selects_the_member_for_a_digest.appmap.json`,
  58 events). Nothing in the change reads `site_archived` on the mail side. The only new
  gate is the controller `before_action` and four raises in write paths.
- `UserNotifications#digest` still builds the mail, and `Email::MessageBuilder#header_args`
  still puts `List-Unsubscribe: <.../email/unsubscribe/<key>>` and
  `List-Unsubscribe-Post: List-Unsubscribe=One-Click` on it (same recording as the next
  line).
- The POST that header advertises is refused. On HEAD, `POST /email/unsubscribe/{key}`
  runs `ReadOnlyMixin#check_readonly_mode`, then `ArchivedSiteMixin#block_if_archived`,
  which raises `Discourse::SiteArchived` from the `before_action` chain.
  `EmailController#perform_unsubscribe` is never entered, no `UPDATE "user_options"` runs,
  and the response is 503 with the full "site archived" HTML error page (6,858 events,
  2.4 MiB, because the error page renders themes, color schemes and the site favicon).
  On BASE the same POST runs `perform_unsubscribe`, `DigestEmailUnsubscriber#unsubscribe`,
  two `UPDATE "user_options"` statements, and answers 302 to `/email/unsubscribed`
  (1,634 events).

The review helper on the two recordings of the frozen scenario:

    changed HTTP server request `POST /email/unsubscribe/{key}` to return 503 instead of 302
      changed function call `lib#requires_login_arg` to function call `lib#block_if_archived`
        and changed to return exception! instead of void
      removed function call `controllers#perform_unsubscribe`
    labels: security.authorization, site.archived, mvc.template

**Why it matters.** The change's stated purpose is to freeze a site while keeping login
working, so that members can still read. Mail keeps flowing from the frozen site, so
members keep receiving digests, mailing-list mode copies and notifications, and every one
of those messages carries an unsubscribe URL that the same site now answers with 503. The
member has no other way out: the preferences form (`PUT /u/:username.json`) and the
per-topic and per-category notification writes are also non-GET and not allowlisted, so
they return 503 too. The one-click header is the RFC 8058 contract that large mail
providers act on, and a `List-Unsubscribe-Post` target that fails is a deliverability signal
against the sending domain.

**Which side.** Introduced by HEAD. On BASE the frozen flag does not exist, and the probe
passes there because `freeze_site` is a no-op, which is the control that the scenario is
valid before the change and not a feature assertion. The archive integration spec on HEAD
(`spec/integration/archive_mode_spec.rb`, 16 examples) covers login, logout, backups,
settings and account creation. It has no example for mail, unsubscribe, or user
preferences.

**What would close it.** Either of: `allow_when_archived :perform_unsubscribe` on
`EmailController` (the action changes only the requesting member's own mail preferences,
which is the same class of self-service the change already allowlists for login, logout
and password reset), or stop the digest, mailing-list and notification mailers when
`site_archived` is set, so no message advertises a URL the site refuses. The first is one
line and keeps the RFC 8058 header truthful for mail already sent.

## Intended changes confirmed by the traces

The 11-entry baseline (login by password, by email token and by login code, logout,
DiscourseConnect account creation, account activation, invite redemption, API post
creation, drafts, admin site-setting update, category creation) recorded the same on
both sides in what it asserts: 0 SQL differences, 0 API differences, 0 scanner findings.
Five traces changed in shape only: `ArchivedSiteMixin#block_if_archived` now runs in the
before-action chain of every non-GET request and returns immediately while the flag is
off. `covers` shows the new function reached by 6 of 11 baselines, `PostCreator#create`,
`InviteRedeemer#redeem` and `Admin::SiteSettingsController#update` by one each.

## Coverage gaps the review leaves open

- `DiscourseConnect#lookup_or_create_user` while archived is exercised by the HEAD-only
  archive spec, not by the baseline, so there is no BASE recording to compare against.
- Other non-GET self-service actions that mail links point at were not recorded:
  `POST /email/unsubscribe/:key` through the HTML form (same action, same result
  expected), `PUT /u/:username.json` notification preferences, `POST /t/:id/notifications`.
  Each is expected to return 503 for the same reason, but only the one-click POST was
  recorded on both sides.
- The digest job trace shows the enqueue, not the send. Whether `Jobs::UserEmail`
  itself skips archived sites was not recorded. Reading the source, it does not check.

## How this review was produced

BASE and HEAD were set up identically: `appmap` gem 1.1 in the development/test groups,
loaded from `spec/rails_helper.rb` when `APPMAP=true`, and `appmap.yml` recording `app` and
`lib` with `emoji.rb`, `upcoming_changes`, `route_format.rb`, `service/base.rb`,
`pretty_text` and `onebox` excluded after the first `check --record` reported two
baselines nondeterministic and one trace of 17,028 events. Function labels
`security.authorization` on `Guardian#can_see?` and `Admin::SiteSettingsController#update`,
`security.authorization, site.archived` on `ArchivedSiteMixin#block_if_archived`,
`PostCreator#create`, `InviteRedeemer#redeem` and `DiscourseConnect#lookup_or_create_user`.
The manifest passes `--order defined`, `LOAD_PLUGINS=0` and
`APPMAP_RECORD_REQUESTS=false`. PostgreSQL 16 with pgvector and Redis 7, both real.

Setup commits: BASE `ddda70fe35a` config, `37a71cbaeb4` baseline, `b76a16d58c7` probe.
HEAD `2e3e5e7d7d0` and `ff1079bc7c7` (cherry-picks), `f1af42146fd` blessed HEAD
recordings, `207d441b8bd` probe with the failing recording kept as evidence.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
