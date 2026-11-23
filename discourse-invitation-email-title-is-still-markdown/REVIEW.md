# REVIEW: discourse 44239, the invitation email still reads the topic title as Markdown

Project: Discourse (`discourse/discourse`), reviewed PR 44239 "SECURITY: Escape topic titles in invitation emails".
BASE `d4296c5ecf2` (parent of the merge), HEAD `67bc74d0d83` (the merge commit, 2026-10-02).
Review date: 2026-10-06. Written from the sanitized, indexed recordings of the probe
`spec/gold_traces/invitation_email_title_markdown_gold_trace_spec.rb` on both sides.

## What the PR does (seen in the recordings)

Both sides record the same shape for a private-message invitation:
`UserNotifications#user_invited_to_private_message` -> `#notification_email` ->
`#send_notification_email` -> `PrettyText.cook` -> `PrettyText.markdown` -> `Email::Renderer#html`.
HEAD adds one step before the cook: the title is HTML-escaped. The probe's first example
(`<img src="x" onerror="alert(1)"> Meeting & planning` as the title) fails on BASE, the
image survives into the mail, and passes on HEAD. That is the PR's own fix.

## What is unchanged

The escaped title is still interpolated into the invitation body
(`user_notifications.invited_to_private_message_body` and the `_to_topic_body` /
`_group_` siblings: `> **[%{topic_title}](%{topic_url})**`) and that body is then
cooked as Markdown with sanitizing off. HTML escaping leaves `[`, `]`, `(`, `)`, `!`
alone, so the title is still Markdown. On both BASE and HEAD:

- title `Payout schedule](https://evil.example/login) [see here`: the mail's first
  link, the bold one in the quote, has `href="https://evil.example/login"`; the real
  topic URL follows as the second and third links.
- title `Weekly sync ![](https://evil.example/open.gif) agenda`: the mail carries
  `<img src="https://evil.example/open.gif">`, a remote image fetched when the
  recipient opens the mail.

Expected: a title renders as text; the only links in the quote are the topic's own.

## Why it matters

Any member who can set a topic title and invite someone (trust level 2 in a PM, which
is what the probe uses) controls the destination of the headline link of an email the
forum sends in its own name, and can embed a tracking image. The PR closed the HTML
half of this; the Markdown half is identical on both sides, so the finding is latent,
not introduced.

## Classification

Latent, unchanged by the PR. Sibling of the fixed behaviour: same template argument,
same cook, different escaping concern (Markdown rather than HTML).
