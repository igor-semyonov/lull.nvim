# lull token files

lull discovers one Slack workspace per file in your token directory
(default `~/.config/lull/tokens/`, overridable via `token_dir` in `setup()`).

## Format

- **Filename = workspace label.** Whatever you name the file is the `[label]`
  shown next to each conversation in the buffer. Use `work`, `oss`, etc.
- **Line 1 = the token.** A Slack **user** token, `xoxp-…` (not a bot token).
- **Line 2 (optional) = API base override**, e.g. `https://slack.com/api/`.
  You almost never need this; it exists for unusual/self-hosted setups.

The file must contain *only* the token (and optional API base). No comments —
line 1 is read verbatim as the token.

## GovSlack

Name the file with a `.gov` suffix (e.g. `agency.gov`) and lull talks to
`https://slack-gov.com/api/` instead of `slack.com`. The label drops the
suffix, so `agency.gov` shows as `[agency]`.

## Setup

```sh
mkdir -p ~/.config/lull/tokens
cp examples/tokens/work ~/.config/lull/tokens/work     # then edit in your token
chmod 600 ~/.config/lull/tokens/work                   # keep it private
```

A file whose token line is empty or still the `xoxp-REPLACE-…` placeholder is
skipped for auth but will produce a Slack error on fetch — replace it with a
real token.

## Token scopes

Create a token at https://api.slack.com/apps (or your workspace's app-token
flow). Recommended user-token scopes:

- **Read:** `channels:read` `groups:read` `im:read` `mpim:read` `users:read`
  `channels:history` `groups:history` `im:history` `mpim:history`
- **Write** (for reply/react/mark-read from lull): `chat:write` `reactions:write`

Missing scopes surface as inline errors in the buffer — they don't crash lull.
