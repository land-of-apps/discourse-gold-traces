# Discourse: the invitation email still reads the topic title as Markdown

<!-- cover:start -->
## At a glance

When someone is invited to a Discourse private message, the invitation email quotes the topic title as a link to the topic. PR 44239 escaped HTML in that title, but the email body is still read as Markdown, so a title can still close the link early and add its own. A title like `Payout schedule](https://evil.example/login) [see here` makes the first, bold link in the email point to the attacker's page; another title can make the email load a remote image. **Security, web content.** Novel, latent on BASE and unchanged by HEAD; a local fix is included.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**With the bug** (HEAD `67bc74d0d83`): the title is HTML-escaped (`unwrapped_html_escape`) and then cooked as Markdown (`cook`, `markdown`). The test fails: the email's first link points to evil.example.

![sequence-head](diagrams/sequence-head.png)

**With the local fix** (`files/fix/fix.patch`): the same calls, but the HTML part is cooked from a copy whose title has Markdown punctuation backslash-escaped. The test passes: the only links go to the topic.

![sequence-fix](diagrams/sequence-fix.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce](#reproduce).

---
<!-- cover:end -->

track          novel (latent, unchanged by HEAD), chain complete (REVIEW, tracker search, CLAIM, local fix, fix trace):
                   fails identically on BASE and HEAD, not reported or fixed upstream when checked
    upstream       discourse/discourse
    what it is     Forum platform. When a member invites someone to a topic or a private message, Discourse mails
                   the invitee a body built from a locale template (`> **[%{topic_title}](%{topic_url})**`) that
                   is cooked as Markdown with sanitizing off. PR 44239 HTML-escapes the title before it goes in
    BASE           d4296c5ecf2   main before pull request 44239
    HEAD           67bc74d0d83   main after pull request 44239 (2 Oct 2026)
    finding        the HTML escape leaves Markdown punctuation alone, so a title of
                   `Payout schedule](https://evil.example/login) [see here` makes the headline link of the
                   invitation point at evil.example, and a title of `Weekly sync ![](https://evil.example/open.gif)
                   agenda` embeds a remote image the recipient's mail client fetches
    severity       medium: a trust-level-2 member who can start a message and invite to it controls the
                   destination of the bold link in an email the forum sends in its own name (phishing primitive),
                   and can plant a tracking pixel; the text part of the mail is unaffected
    kind           same template argument, same cook, second escaping concern (Markdown) left where the first
                   (HTML) was fixed
    descends from  the blind review of pull request 44239
    queue          recent merged Discourse PRs, 6 Oct 2026

The review is in [REVIEW.md](REVIEW.md). No gold trace reached the invitation body, so a mailer spec with three
examples was added, each building a private message, retitling it, inviting a second user through
`Topic#invite` and rendering `UserNotifications.user_invited_to_private_message` through `Email::Renderer`: raw
HTML in the title (the PR's own case), a title that closes the Markdown link early, a title carrying a Markdown
image. The HEAD recording of each is `Email::Renderer#html -> UserNotifications#user_invited_to_private_message
-> #notification_email -> #send_notification_email -> Emoji.gsub_emoji_to_unicode -> PrettyText.cook ->
PrettyText.markdown` (`files/evidence/head-tree.txt`); the rendered HTML is asserted in the spec output
(`probe-on-head.txt`: `.FF`, the external href and the external img src present).

Latent, not introduced: BASE fails the same two examples the same way, plus the HTML one that 44239 fixed
(`probe-on-base.txt`, `base-tree.txt`: same call shape, one escape fewer).

## Is it known upstream

Checked 6 Oct 2026 21:05 UTC, review committed 6 Oct 2026 20:52 UTC (`c8d53e9` in goldtrace-examples).
discourse/discourse issues and pull requests (open and closed) searched for: "invite email markdown title",
"invitation email topic title link", "topic title markdown email", "invited_to_topic_body", "escape topic title
email", "html_escape topic_title"; the repository's published security advisories (20 most recent, to 22 Sep 2026)
read. Results: 44239 itself (merged 2 Oct 2026, HTML only); no advisory on invitation emails. Commits on main
after HEAD touching `user_notifications.rb` (44240, 44126, 44232, to 5 Oct 2026) do not change the invite title
argument or the cook. Not reported, not fixed: novel. If a report with a date before 6 Oct 2026 turns up, this
becomes `reported` and the date goes here.

## What is done and what remains

The chain is complete; nothing remains for this case.

| step | where |
| --- | --- |
| REVIEW, written from the recordings | `REVIEW.md`, committed `c8d53e9` (6 Oct 2026 20:52 UTC) |
| dated tracker search | "Is it known upstream" above |
| CLAIM, quoting the review | `CLAIM.md`; the assertion is `files/fix/spec/gold_traces/invitation_email_title_markdown_gold_trace_spec.rb` |
| local fix | `files/fix/fix.patch`: the HTML part is cooked from a copy of the body whose title has Markdown punctuation backslash-escaped after the HTML escape; the text part keeps the plain title. Branch `appmap-invite-fix` = HEAD + the AppMap config commit + `68ac1588185` (fix and spec) |
| fix trace | `files/evidence/fix-traces/` (sanitized, cookies redacted, indexed), stable across two recordings (`stability.txt`), tree in `fix-tree.txt` |

Expected on HEAD: `expected [...] not to include "https://evil.example/login"` and
`expected [...] not to include "https://evil.example/open.gif"`, the HTML example passes (`probe-on-head.txt`).
Expected on the fix: `3 examples, 0 failures` (`probe-on-fix.txt`), and `spec/mailers/user_notifications_spec.rb -e invit`
(the PR's own "invitation email titles" group among them) `64 examples, 0 failures, 3 pending`. The fix tree has the
same shape as HEAD's; the difference is in the cooked string, which the sanitizer tokenizes, so the proof of the
fix is the spec output, and the trace shows the fix added no call and removed none.

The AppMap MCP tools were not available in the session that produced this case, so the sanitized, indexed
recordings were read with `files/fixtree.py` (call tree filtered by class and SQL pattern). With the MCP available,
`get_call_tree` on any recording in `files/evidence/*-traces/` gives the same view.

Nothing is sent upstream; the fix branch exists only to show what the trace looks like once the cause is removed.

## Reproduce

Rig: Docker `redis:7.0.7` on 6380 and `pgvector/pgvector:pg16` on 5433 (password `discourse`), mise Ruby 3.4.3 and
Node 22 on PATH, `~/.appmap/bin` on PATH; environment `PGHOST=localhost PGPORT=5433 PGUSER=postgres
PGPASSWORD=discourse DISCOURSE_REDIS_PORT=6380 REDIS_URL=redis://localhost:6380 RAILS_ENV=test LOAD_PLUGINS=0`.
Two worktrees of discourse/discourse: `appmap-invite-base` at `d4296c5ecf2` and `appmap-invite-head` at
`67bc74d0d83`, each with the AppMap config commit cherry-picked (`appmap.yml`, the `appmap` gem, test setup; see
`../discourse-archived-site-blocks-digest-unsubscribe/`). In each worktree: `bundle install`,
`pnpm install --frozen-lockfile` (a symlinked `node_modules` is not enough: the pretty-text bundle build needs the
per-package modules), `bin/rake db:create db:migrate` once, `bin/rake assets:precompile:pretty_text`. Then:

    REPO=/path/to/discourse ./reproduce.sh              # claim spec on HEAD (2 failures), fix applied, claim spec (passes)
    REPO=/path/to/discourse BASE=1 ./reproduce.sh       # first runs the spec on BASE (3 failures, incl. the PR's own)
    REPO=/path/to/discourse RECORD=1 ./reproduce.sh     # plus the fix traces, stability counts and tree
    REPO=/path/to/discourse AGENT=0 ./reproduce.sh      # same result with the AppMap gem disabled

Without the rig: on any checkout at or after 67bc74d0d83, retitle a message to
`Payout schedule](https://evil.example/login) [see here`, invite a user to it, and open the invitation mail in
`/rails/mailers` or the sent mail: the bold link in the quote points at evil.example.
