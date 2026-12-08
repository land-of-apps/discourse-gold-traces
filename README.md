# discourse gold trace examples

<!-- cover:start -->
## The issues in this repository

Each issue has its own folder with its own README and `reproduce.sh`. Pick one, open its folder, and follow "Reproduce it". The pictures are drawn from the recordings in that folder.

### [Discourse: a visitor who is not signed in could fetch secure uploads from a login-only forum](controls/discourse-anonymous-secure-upload-when-login-required/)

Discourse can mark uploads as secure and can require login for the whole forum. On BASE, a visitor who was not signed in could still fetch a secure upload attached to a public post on a login-only forum: the check only asked whether the post could be seen, and never whether login was required. This is CVE-2023-49099, in production for about four years; the fix refuses guests. **Security, access control, web requests.** Control case: the defect is on BASE and HEAD fixes it.

[![What goes wrong](controls/discourse-anonymous-secure-upload-when-login-required/diagrams/issue-flow.svg)](controls/discourse-anonymous-secure-upload-when-login-required/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `50911b257`): the guardian checks only whether the post is visible; the guest gets a signed URL. The test fails.

![sequence-base](controls/discourse-anonymous-secure-upload-when-login-required/diagrams/sequence-base.png)

**After** (HEAD `1b2882363`): `handle_secure_upload_request` refuses an anonymous visitor when login is required (`Discourse::InvalidAccess`).

![sequence-head](controls/discourse-anonymous-secure-upload-when-login-required/diagrams/sequence-head.png)

</details>

Reproduce: [controls/discourse-anonymous-secure-upload-when-login-required/](controls/discourse-anonymous-secure-upload-when-login-required/) (see its README).

### [Discourse: a frozen site keeps mailing digests whose unsubscribe link it now refuses](discourse-archived-site-blocks-digest-unsubscribe/)

PR 'Add archive mode for frozen sites' lets a Discourse site be frozen read-only. But a frozen site still builds and sends digest emails, and those emails carry a one-click unsubscribe link that the frozen site now refuses with a 503 error page. Members keep getting mail they cannot stop, and mail providers see a broken unsubscribe. **Resiliency, web requests, email.** Novel, medium, introduced by HEAD.

[![What goes wrong](discourse-archived-site-blocks-digest-unsubscribe/diagrams/issue-flow.svg)](discourse-archived-site-blocks-digest-unsubscribe/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `ebfb4dcae46`): the digest is built with its unsubscribe header, and the one-click POST runs `perform_unsubscribe`, updates `user_options` and redirects (302).

![sequence-base](discourse-archived-site-blocks-digest-unsubscribe/diagrams/sequence-base.png)

**After** (HEAD `0e4f5ade3cf`): the frozen site still builds the digest, but the unsubscribe POST is stopped by `block_if_archived` (`Discourse::SiteArchived`, 503). `perform_unsubscribe` never runs.

![sequence-head](discourse-archived-site-blocks-digest-unsubscribe/diagrams/sequence-head.png)

</details>

Reproduce: [discourse-archived-site-blocks-digest-unsubscribe/](discourse-archived-site-blocks-digest-unsubscribe/) (see its README).

### [Discourse: the invitation email still reads the topic title as Markdown](discourse-invitation-email-title-is-still-markdown/)

When someone is invited to a Discourse private message, the invitation email quotes the topic title as a link to the topic. PR 44239 escaped HTML in that title, but the email body is still read as Markdown, so a title can still close the link early and add its own. A title like `Payout schedule](https://evil.example/login) [see here` makes the first, bold link in the email point to the attacker's page; another title can make the email load a remote image. **Security, web content.** Novel, latent on BASE and unchanged by HEAD; a local fix is included.

[![What goes wrong](discourse-invitation-email-title-is-still-markdown/diagrams/issue-flow.svg)](discourse-invitation-email-title-is-still-markdown/)

<details><summary>Show the before and after traces</summary>

**With the bug** (HEAD `67bc74d0d83`): the title is HTML-escaped (`unwrapped_html_escape`) and then cooked as Markdown (`cook`, `markdown`). The test fails: the email's first link points to evil.example.

![sequence-head](discourse-invitation-email-title-is-still-markdown/diagrams/sequence-head.png)

**With the local fix** (`files/fix/fix.patch`): the same calls, but the HTML part is cooked from a copy whose title has Markdown punctuation backslash-escaped. The test passes: the only links go to the topic.

![sequence-fix](discourse-invitation-email-title-is-still-markdown/diagrams/sequence-fix.png)

</details>

Reproduce: [discourse-invitation-email-title-is-still-markdown/](discourse-invitation-email-title-is-still-markdown/) (see its README).

### [Discourse: the Markdown view of a topic hides whispers from admins the JSON view shows them](discourse-markdown-topic-hides-whispers-from-admins/)

Discourse whispers are staff-only posts inside a topic. PR 43843 added Markdown versions of topic pages (`/t/…/123.md`). The Markdown view decides who may see whispers by its own rule (membership of the whisper group), while every other view treats admins as whisperers. So an admin outside that group sees the whisper in the normal and JSON views, but it is silently missing from the Markdown view, and its Markdown permalink answers 404. Nobody sees more than they should; admins see less. **Access control, web requests, SQL.** Novel, low, introduced by HEAD.

[![What goes wrong](discourse-markdown-topic-hides-whispers-from-admins/diagrams/issue-flow.svg)](discourse-markdown-topic-hides-whispers-from-admins/)

<details><summary>Show the before and after traces</summary>

**The JSON view** (HEAD `2b08f13114f`): `visible_post_types` and `whisperer?` let the admin see the whisper; the post stream has both posts.

![sequence-json](discourse-markdown-topic-hides-whispers-from-admins/diagrams/sequence-json.png)

**The Markdown view** (HEAD `2b08f13114f`): the same checks pass, then `TopicRenderer#render` queries `group_users`, finds no row, and drops the whisper.

![sequence-markdown](discourse-markdown-topic-hides-whispers-from-admins/diagrams/sequence-markdown.png)

</details>

Reproduce: [discourse-markdown-topic-hides-whispers-from-admins/](discourse-markdown-topic-hides-whispers-from-admins/) (see its README).

### [Discourse: a refused API key gets a 500 from the topic JSON view where every other route says 403](discourse-scoped-api-key-refusal-on-topic-json-is-500/)

Discourse API keys can be limited to certain topics. When a key asks for something it may not see, every route answers 403 Forbidden, except the topic JSON view (`/t/{id}.json`), which answers 500 Internal Server Error. Its error handler checks the key again, the check fails again, and the second refusal escapes the handler. Nothing leaks, but a client sees a server crash instead of 'forbidden', and every refused request is logged as a server error. **Resiliency, web requests, access control.** Novel, low, on BASE and unchanged by HEAD (PR 43875).

[![What goes wrong](discourse-scoped-api-key-refusal-on-topic-json-is-500/diagrams/issue-flow.svg)](discourse-scoped-api-key-refusal-on-topic-json-is-500/)

<details><summary>Show the before and after traces</summary>

**The HTML view** (HEAD `8a02a2cc9d6`): the key check refuses, `rescue_discourse_actions` handles it once, and the answer is 403.

![sequence-html](discourse-scoped-api-key-refusal-on-topic-json-is-500/diagrams/sequence-html.png)

**The JSON view** (HEAD `8a02a2cc9d6`): the handler checks the key again and raises again from inside itself; Rails retries the handler, the same thing happens, and the answer is 500.

![sequence-json](discourse-scoped-api-key-refusal-on-topic-json-is-500/diagrams/sequence-json.png)

</details>

Reproduce: [discourse-scoped-api-key-refusal-on-topic-json-is-500/](discourse-scoped-api-key-refusal-on-topic-json-is-500/) (see its README).
<!-- cover:end -->

AppMap gold trace review cases for discourse: each case folder holds the setup files Devin wrote (appmap.yml, the gold trace manifest, focused tests, setup scripts), the recordings, the review, and a `reproduce.sh` that rebuilds it.

How every case is built is in [PROTOCOL.md](PROTOCOL.md). Folder layout is the same as the original `evlawler/goldtrace-examples` repository, so relative paths in the scripts still work.

## Cases

- [`controls/discourse-anonymous-secure-upload-when-login-required`](controls/discourse-anonymous-secure-upload-when-login-required) — from `main`
- [`discourse-archived-site-blocks-digest-unsubscribe`](discourse-archived-site-blocks-digest-unsubscribe) — from `main`
- [`discourse-invitation-email-title-is-still-markdown`](discourse-invitation-email-title-is-still-markdown) — from `devin/1791319959-discourse-44239-invite-title-markdown`
- [`discourse-markdown-topic-hides-whispers-from-admins`](discourse-markdown-topic-hides-whispers-from-admins) — from `main`
- [`discourse-scoped-api-key-refusal-on-topic-json-is-500`](discourse-scoped-api-key-refusal-on-topic-json-is-500) — from `main`

Copied from `evlawler/goldtrace-examples` on 2026-11-23. That repository is unchanged and still holds the full history and Devin's original branches.
