# Discourse: a frozen site keeps mailing digests whose unsubscribe link it now refuses

<!-- cover:start -->
## At a glance

PR 'Add archive mode for frozen sites' lets a Discourse site be frozen read-only. But a frozen site still builds and sends digest emails, and those emails carry a one-click unsubscribe link that the frozen site now refuses with a 503 error page. Members keep getting mail they cannot stop, and mail providers see a broken unsubscribe. **Resiliency, web requests, email.** Novel, medium, introduced by HEAD.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `ebfb4dcae46`): the digest is built with its unsubscribe header, and the one-click POST runs `perform_unsubscribe`, updates `user_options` and redirects (302).

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `0e4f5ade3cf`): the frozen site still builds the digest, but the unsubscribe POST is stopped by `block_if_archived` (`Discourse::SiteArchived`, 503). `perform_unsubscribe` never runs.

![sequence-head](diagrams/sequence-head.png)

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
    what it is     Forum and community platform, with digest and notification email
    stack          Ruby, Rails 8, PostgreSQL, Redis, RSpec request specs, Sidekiq jobs
    BASE           ebfb4dcae46   the commit before the change
    HEAD           0e4f5ade3cf   the change, "FEATURE: Add archive mode for frozen sites
                                 with login (#42934)"
    change merged  14 Sep 2026
    reviewed       21 Sep 2026, still present on upstream main (174 commits later)
    taxonomy       introduced by HEAD, functional regression in a self-service path,
                   CWE-1059-adjacent (contract advertised in mail not honored), RFC 8058

This is a novel-finding case for the [protocol](../PROTOCOL.md): a recently merged change
reviewed blind, with no known bug to look for. The review the PR would have received is in
[REVIEW.md](REVIEW.md). This README records how it was produced, one section per stage.

## What the application does

Discourse mails its members: activity digests on a schedule (`Jobs::EnqueueDigestEmails`
selects who is due, `UserNotifications#digest` builds the mail), mailing-list copies of
posts, and notifications. Every such mail carries an unsubscribe key. The mail builder puts
it in the headers as `List-Unsubscribe: <https://site/email/unsubscribe/<key>>` with
`List-Unsubscribe-Post: List-Unsubscribe=One-Click`, the RFC 8058 pair that lets a mail
client unsubscribe with a single POST and no session. `EmailController#perform_unsubscribe`
answers that POST, turns off the member's digests and mailing-list mode, and redirects to a
confirmation page.

The change under review adds a `site_archived` setting for sites that are being frozen but
should stay readable to members who sign in. Every controller gets a
`before_action :block_if_archived` that refuses any request other than GET or HEAD with a
503 "site archived" page unless the action is on an allowlist. The allowlist covers login
by password, email token and login code, logout, OAuth completion, password reset, account
activation, backups, and turning the flag back off.

## Stage 1: where the change is

`lib/archived_site_mixin.rb` (the hook and the `allow_when_archived` class method),
`ApplicationController` (installs the hook), `SessionController` (skips it), allowlists on
`UsersController`, `StaticController`, `Users::OmniauthCallbacksController`,
`Admin::BackupsController` and `Admin::SiteSettingsController`, and raises in
`PostCreator#create`, `InviteRedeemer#redeem`, `DiscourseConnect#lookup_or_create_user` and
`User::Action::CreateFromVerifiedEmail`. Nothing in the diff touches mail, jobs, or
`EmailController`. That absence is what stage 4 turned into a question.

## Stage 0: prerequisites

Before anything AppMap, on the BASE commit: Ruby 3.4.10, Node 22.23.2 (Node 20 is refused
by the asset toolchain), pnpm 10.34.5, `bundle install` and `pnpm install` clean, a real
PostgreSQL 16 with the `vector` extension (the plain PostgreSQL image fails
`db:migrate` at `structure.sql:44: extension "vector" is not available`) and Redis 7,
`bin/rake db:create db:migrate` on a fresh test database, `bin/rspec` on the login and
email request specs green against that database, and `bin/rails s` answering
`/srv/status` and `/latest.json` with 200 (`evidence/stage0-server.log`). Discourse
carries no AppMap configuration of its own, so the setup is fresh.

## Stage 2: the baseline on BASE

**The project's own tests.** Eleven request examples chosen for the decisions the change
would sit on: login by password, by email token and by login code, logout, first-time
DiscourseConnect account creation, account activation, invite redemption, API post
creation through `PostCreator`, draft creation, admin site-setting update, category
creation. No existing test on BASE knows about archiving, so the baseline is the ordinary
behavior those paths have before the flag exists.

**Recording depth.** `appmap.yml` records `app` and `lib`. Six labelled functions:
`Guardian#can_see?` and `Admin::SiteSettingsController#update` as
`security.authorization`, and `ArchivedSiteMixin#block_if_archived`, `PostCreator#create`,
`InviteRedeemer#redeem` and `DiscourseConnect#lookup_or_create_user` as
`security.authorization, site.archived` (the first of those does not exist on BASE, so the
label waits for HEAD). The agent loads from `spec/rails_helper.rb` under `APPMAP=true`.

**Getting the baseline stable.** The first `check --record` passed every test and failed
two entries for nondeterminism (login code, invite redemption), and the category trace was
4.8 MiB and 17,028 events, most of it `Emoji.replacement_code`. Excluding `emoji.rb`,
`upcoming_changes`, `route_format.rb`, `service/base.rb`, `pretty_text` and `onebox` from
the recorded packages, with `--order defined`, `LOAD_PLUGINS=0` and
`APPMAP_RECORD_REQUESTS=false` in the manifest, made all eleven stable
(`evidence/base-check-record.log`, size warnings remain on the post-import entry, 4.9 MiB
of SQL, kept because it is the one baseline through `PostCreator`). Blessed: seeded 11.

## Stage 3: apply the change

Config and baseline commits cherry-picked onto HEAD without conflict. `check --record`
with the same eleven entries: all pass, all stable (`evidence/head-check-record.log`).

## Stage 4: review the drift and the coverage

`appmap-review compare` of the two baselines (`evidence/compare-gold-traces.log`):

    Traces: 5 changed, 0 new, 0 removed.
    SQL: 0 new queries, 0 removed.
    API: no breaking change, 0 other difference(s).
    Scanner findings: 0 new, 0 resolved.

The five changes are the new `block_if_archived` call in the before-action chain of every
write, returning at once because the flag is off. `covers` (`evidence/covers-head.log`):
`block_if_archived` reached by 6 of 11, `PostCreator#create`, `InviteRedeemer#redeem` and
`SiteSettingsController#update` by one each, `perform_unsubscribe` by none.

So the changed code is reached and the compare is silent, which says the baseline never
runs with the flag on. The change's own integration spec on HEAD does (16 examples), and
lists what it means to keep working while frozen: login, logout, password reset,
activation, backups, unfreezing. Reading that list against the hook that now sits on every
controller, the question stage 4 produced was: what else does a frozen site still do that
depends on a member being able to POST? The site still sends mail, and mail carries a
POST target. No test on either side covered it.

## Stage 5: go deep on that area, on both branches

One probe file, `spec/requests/goldtrace_archived_unsubscribe_probe_spec.rb`, identical on
both branches, built from the project's own fabricators, `UserNotifications.digest` and
`Jobs::EnqueueDigestEmails`. `freeze_site` sets `site_archived` when the setting exists and
does nothing otherwise, so the same file runs on BASE as the control. Three examples,
each asserting an invariant:

- site not frozen: the digest's `List-Unsubscribe` URL answers the one-click POST with 302
  and `email_digests` becomes false (control)
- site frozen: the digest is still built with the one-click header, and its URL still
  answers the POST the same way
- site frozen: `Jobs::EnqueueDigestEmails` still selects the member and enqueues a digest

On BASE: 3 examples, 0 failures (`evidence/probe-rspec-base.log`). On HEAD: 3 examples,
1 failure, `expected: 302, got: 503` on the frozen POST (`evidence/probe-rspec-head.log`).
The third example passing on HEAD is half of the finding: the mail side did not learn
about the flag. Recordings of all six runs are under
`files/{base,head}/gold_traces/evidence/probe/`. The failing one cannot be a gold trace,
so it is kept as evidence.

## Stage 6: compare and review

The frozen scenario, BASE recording against HEAD recording, in the review helper's
single-recording mode (`evidence/compare-probe-adhoc.log`, `evidence/probe-diff.txt`):

    Traces: 1 changed.
    changed HTTP server request `POST /email/unsubscribe/{key}` to return 503 instead of 302
      changed function call `lib#requires_login_arg` to function call `lib#block_if_archived`
        and changed to return exception! instead of void
      removed function call `controllers#perform_unsubscribe`
    labels: security.authorization, site.archived, mvc.template
    Test failures recorded: 1.

BASE: `check_readonly_mode`, `perform_unsubscribe`, `DigestEmailUnsubscriber#unsubscribe`,
two `UPDATE "user_options"`, 302. HEAD: `check_readonly_mode`, `block_if_archived` raising
`Discourse::SiteArchived`, the archived error page rendered (themes, color schemes,
favicon queries), 503, no update. The review is [REVIEW.md](REVIEW.md): one finding,
medium, introduced by HEAD, a frozen site keeps mailing members and refuses the
unsubscribe its own mail advertises, with no other write path left to them either.

**Which stage made it visible.** Stage 5, from a question stage 4 asked about the change's
own contract rather than its diff. The compare of the baselines said "5 changed, nothing
else", and the diff has no mail in it, so a reader of either would stop. The new hook is
global and the allowlist is the contract, so the review asked which member-facing POSTs the
frozen site still invites, and mail was the one channel that keeps running unattended.
Under the protocol this is a change introduced by HEAD, not a defect on BASE: on BASE the
flag does not exist and the control passes.

## What the stand-ins could not show

Mail is built but not sent (RSpec's `ActionMailer` test delivery). The headers asserted
are the ones a real send would carry. The digest job trace shows the enqueue, not
`Jobs::UserEmail` delivering. Database and Redis are real, `site_archived` is set through
`SiteSetting` the way the application reads it. Whether a mail provider would act on the
failing one-click target is outside the trace.

## Tool limitations met

- The gold-traces engine seeds only passing tests, so the HEAD side of the probe cannot be
  a gold trace, so it is committed as evidence and compared with the review helper's
  `--base-appmap/--head-appmap` mode, which is in the release skills
  (`~/.appmap/skills`) but not in the clone of main used for the baseline commands.
- `covers` matched `block_if_archived` on HEAD only. On BASE the function does not exist,
  and the tool says so as "no baseline runs it", indistinguishable from an uncovered
  function without reading the source.
- The 503 error page makes the HEAD recording four times the BASE one (6,858 events
  against 1,634), so the diff is 426 added nodes for what is one raise and one template.
  AppMap CLI 3.203.0 reports moved blocks as removed plus added.
- Package-level `exclude` in `appmap.yml` was needed for `Emoji.replacement_code`. The
  global `exclude` list did not remove singleton methods.

## What is in this folder

    REVIEW.md          the AppMap behavioral review, findings first, with setup notes at the end
    files/base/        every file the setup added on top of BASE: appmap.yml, Gemfile and
                       Gemfile.lock with the agent, spec/rails_helper.rb, .gitignore, the probe,
                       gold_traces/ with manifest, eleven baselines and the three BASE probe
                       recordings under evidence/probe/
    files/head/        the same on top of HEAD, with the HEAD probe recordings (one failed)
    evidence/          stage 0 server log, engine and compare logs, covers output, rspec output
                       for the probe on both sides, the probe diff and change reports
    reproduce.sh       rebuilds both branches in ./repo and runs both comparisons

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
`pgvector/pgvector:pg16` image works) and Redis 6.2 or newer. Set `PGHOST`, `PGPORT`,
`PGUSER`, `PGPASSWORD` and `REDIS_URL`. Expect the probe to print `3 examples, 0 failures`
on `appmap-base` and `3 examples, 1 failure` on `appmap-head`.

## The commits the setup made

On `appmap-base`:

    ddda70fe35a config: AppMap recording for the Rails app, archive and account-creation decisions labelled
    37a71cbaeb4 chore(gold-traces): baseline for login, account creation, content and admin writes
    b76a16d58c7 test(probe): one-click unsubscribe from a digest on a frozen site, passes here,
                recordings kept as evidence

On `appmap-head`, the first two above cherry-picked, then:

    f1af42146fd chore(gold-traces): bless HEAD recordings, archive-mode before_action now on every write
    207d441b8bd test(probe): one-click unsubscribe from a digest on a frozen site, recordings kept
                as evidence

Repositories and commits are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
