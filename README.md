# discourse gold trace examples

AppMap gold trace review cases for discourse: each case folder holds the setup files Devin wrote (appmap.yml, the gold trace manifest, focused tests, setup scripts), the recordings, the review, and a `reproduce.sh` that rebuilds it.

How every case is built is in [PROTOCOL.md](PROTOCOL.md). Folder layout is the same as the original `evlawler/goldtrace-examples` repository, so relative paths in the scripts still work.

## Cases

- [`controls/discourse-anonymous-secure-upload-when-login-required`](controls/discourse-anonymous-secure-upload-when-login-required) — from `main`
- [`discourse-archived-site-blocks-digest-unsubscribe`](discourse-archived-site-blocks-digest-unsubscribe) — from `main`
- [`discourse-invitation-email-title-is-still-markdown`](discourse-invitation-email-title-is-still-markdown) — from `devin/1791319959-discourse-44239-invite-title-markdown`
- [`discourse-markdown-topic-hides-whispers-from-admins`](discourse-markdown-topic-hides-whispers-from-admins) — from `main`
- [`discourse-scoped-api-key-refusal-on-topic-json-is-500`](discourse-scoped-api-key-refusal-on-topic-json-is-500) — from `main`

Copied from `evlawler/goldtrace-examples` on 2026-11-23. That repository is unchanged and still holds the full history and Devin's original branches.
