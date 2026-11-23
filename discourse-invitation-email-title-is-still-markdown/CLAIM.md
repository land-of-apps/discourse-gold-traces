# CLAIM

Quoting REVIEW.md (review date 2026-10-06, committed c8d53e9; HEAD 67bc74d0d83 of discourse/discourse#44239):

> The escaped title is still interpolated into the invitation body (`> **[%{topic_title}](%{topic_url})**`) and that
> body is then cooked as Markdown with sanitizing off. HTML escaping leaves `[`, `]`, `(`, `)`, `!` alone, so the
> title is still Markdown. [...] the mail's first link, the bold one in the quote, has
> `href="https://evil.example/login"` [...] the mail carries `<img src="https://evil.example/open.gif">`.

Claim: in the HTML part of a topic or private-message invitation email, the only links are the topic's own and
there is no image the title named; the title appears as text. The text part keeps the plain title (the PR's own
specs, "invitation email titles", still pass).

Failing examples on HEAD (and BASE): `spec/gold_traces/invitation_email_title_markdown_gold_trace_spec.rb`,
"links only to the topic when the title closes the Markdown link early" and
"does not fetch a remote image named in the title".

Expected after the local fix (files/fix/fix.patch: the HTML part is cooked from a copy of the body whose title has
Markdown punctuation backslash-escaped after the HTML escape; the text part is unchanged): all three examples pass,
and the fix trace keeps the same shape (`send_notification_email -> PrettyText.cook -> Email::Renderer#html`).
