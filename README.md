# Lux for Orca

Adds **Lux** to Orca's "Run on" menu: each workspace gets its own container on
[lux](https://github.com/marcioapm/lux), stopped while the workspace sleeps.

| Orca | lux |
| --- | --- |
| create | `lux run`, labelled with Orca's instance id |
| sleep / wake | `lux stop` / `lux resume` |
| delete | `lux terminate` |

Orca connects over SSH through `lux exec`, which starts `sshd` per connection.
No port is opened, and lux and luxmux need no changes.

## Set up

1. Have `lux` (signed in), `jq`, `git` and OpenSSH on this machine.
2. In Orca's experimental settings, turn on **Cloud VM**.
3. Run `orca-ide plugin install marcioapm/lux-orca` (`orca` on macOS). It prints
   what the plugin may do and the command that approves it.
4. Create a workspace and pick **Lux** under "Run on".

On Linux, use `orca-ide`: outside Orca's own terminals, `orca` is usually the
GNOME screen reader, which starts talking.

`~/.config/lux-orca/config.json` is optional; every key has a default:

| Key | Default |
| --- | --- |
| `tenant` | `LUX_TENANT`; required with an operator key |
| `image` | `ghcr.io/marcioapm/luxmux:0.5.0`; any Debian or Ubuntu image with an `agent` user, git, jq and (for `GH_TOKEN`) gh |
| `pool`, `size` | `ondemand-amd64`, `od-2-amd64` |
| `egress` | GitHub, npm, Node, Ubuntu, Debian, Anthropic and OpenAI hosts, space separated |
| `llm_url` | none; the root of an LLM proxy, without `/v1` |
| `github_accounts` | none; the `gh` login to use for each repository owner (see Secrets) |
| `agy_models` | `claude-haiku-4-5,gemini-3.1-flash-lite`; the models agy offers, first one used |

## Secrets

Optional, in `~/.config/lux-orca/secrets.env`, which must be `chmod 600`:

```
LLMPROXY_API_KEY=...
GH_TOKEN_my-user=...
GH_TOKEN_my-company=...
```

- `LLMPROXY_API_KEY`, with `llm_url` set, points Claude Code, Codex,
  OpenCode 1 and 2, and agy at the proxy.
- `GH_TOKEN_<owner>`, the owner in lowercase, is for that owner's GitHub
  repositories. A workspace gets only the token of its own repository's owner,
  as `GH_TOKEN`: lux clones with it, and `git` and `gh` fetch and push with it
  inside. A plain `GH_TOKEN` is for owners without one of their own.
- Or keep no GitHub token here, and name your `gh` logins in `config.json`:
  `"github_accounts": { "my-user": "my-user", "my-company": "my-work-login" }`.
  Every create and wake then asks `gh auth token` for that login's current
  token. It can do everything the login can. A `GH_TOKEN_<owner>` wins over it.

Any agent in the workspace can read them. A fine-grained `GH_TOKEN_<owner>`
limits what a GitHub token gives away.

Both are lux env secrets: lux does not store them, and they are not in the
home directory or its snapshots. Each wake reads this file again, so edit a
value here to rotate it. A workspace keeps the set of names it was created
with: adding a secret later needs a new workspace.

## Limits

- Sleep keeps `/workspace` and the home directory. Processes end.
- Each workspace adds one line, `run_…`, to `~/.ssh/known_hosts`. Deleting the
  workspace leaves it there; it is harmless.
- The first connection uploads Orca's server (about 215 MB on disk) from this machine.

## Change it

Edit `src/`, run `./build.sh`, and load the folder with
`orca-ide plugin dev load <this folder>`. Orca runs recipes from the user's
repository, so the scripts are inlined into `recipes/lux.json`.
