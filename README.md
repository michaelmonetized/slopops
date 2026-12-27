# SlopOps

**SlopOps** (`slopops`) is an Omarchy (`omarchy-shell`) Quickshell status bar widget for Hyprland that puts your Tailscale fleet, Vercel deployments, Sentry errors (cloud or self-hosted), PostHog traffic (US, EU, or self-hosted), and GitHub issues/PRs into one tabbed popup. Every integration is optional and degrades gracefully — configure only the services you use.

![SlopOps popup showing the Fleet tab active alongside Deploys, Sentry, Traffic, and Issues tabs, with 5/6 synthetic Tailscale hosts online (devbox idle, build-01 and worker-02 running T3 threads, edge-eu without T3, db-staging needing a T3 credential, and nas-backup offline)](docs/preview.png)

*Fleet tab preview (synthetic data): `devbox` and `build-01` have ports `22` and `5900` open; `worker-02`, `edge-eu`, and `db-staging` have port `22` open and `5900` closed; `nas-backup` is offline. See the [Fleet Status-Light Legend](#fleet-status-light-legend) for all states, or switch tabs with a click or keys `1`–`5`.*

```bash
omarchy plugin add https://github.com/michaelmonetized/slopops.git --enable
```

Zero tokens required to start — see [Installation & Quickstart](#installation--quickstart) for optional API credentials and the local `./install.sh` workflow.

[What It Shows](#what-it-shows) · [Installation & Quickstart](#installation--quickstart) · [Requirements](#requirements) · [Update and Uninstall](#update-and-uninstall) · [Configuration Reference](#configuration-reference) · [Credentials and Environment Variables](#credentials-and-environment-variables) · [Tailscale Fleet, SSH Quick Shell, and T3 Code](#tailscale-fleet-ssh-quick-shell-and-t3-code) · [Troubleshooting](#troubleshooting) · [Local CI & Contributing](#local-ci--contributing) · [Files](#files) · [License](#license)

## What It Shows

One icon on the Omarchy status bar opens a five-tab operational panel. Use only what you have: Fleet works out of the box with Tailscale, Issues works with `gh auth login`, and Deploys, Sentry, and Traffic activate as soon as you add their tokens.

| Tab | What it shows | Click action | Needs |
|---|---|---|---|
| **Fleet** | Online/offline Tailscale machines, TCP port reachability (default `22`, `5900`), and optional live T3 Code session counts | Open a quick SSH shell (or local shell for this machine) in a new terminal | `tailscale` (optional: `ssh`, `t3`) |
| **Deploys** | Vercel production deployments grouped by project, newest first; projects with `ERROR` deploys since their last `READY` deploy are pinned on top with `!` and an error count | Open latest deployment URL in browser | `VERCEL_TOKEN` |
| **Sentry** | Unresolved issues from the last 24 hours grouped by project, highest frequency first, with severity and event counts | Open issue in Sentry, or click `+ issue` to promote it into a GitHub issue | `SENTRY_TOKEN`, `SENTRY_ORG` (optional: `gh` + `issueRepo`) |
| **Traffic** | PostHog all-time event total, hoverable 30-day daily bar chart, and top 12 project totals | Hover (or step with `Up`/`Down`) to inspect daily counts | `POSTHOG_KEY` |
| **Issues** | Open GitHub issues and pull requests (up to 100, newest updated first) across repositories owned by `ghOwner` (default: authenticated `gh` user) | Open issue or PR in browser | `gh auth login` |

### Bar Badge States

The bar icon carries a status indicator and a plain-text hover tooltip so status never depends on color alone:

| Priority / State | Tooltip Text | Trigger Condition | Color Cue |
|---|---|---|---|
| **1. Alert** | `ops: alert - <N> deploy project(s) failing · <M> sentry event(s)` | One or more failing Vercel production projects or unresolved 24h Sentry events (appends `+` if truncated, plus any active warnings) | Red |
| **2. Warning** | `ops: warning - <reason>` | An API/auth/config error on a configured service, one or more offline Tailscale peers, or zero services configured/active | Yellow |
| **3. Nominal** | `ops: nominal` | At least one service is active/configured and every configured service is healthy | Green |
| **Checking** | `ops: checking...` | Initial startup before the first background status check completes | Yellow |

Partial-token setups stay **Nominal** (green) when the services you configured are healthy; unconfigured tabs simply display a setup hint inside the popup.

### Fleet Status-Light Legend

Each Fleet row pairs status lights with plain-text summaries and hover tooltips (Deploys also uses `!` prefixes, text status pills such as `READY`/`ERROR`/`CANCELED`, and `<N> err` counts):

| Light State | Meaning | Row Text / Tooltip Equivalent |
|---|---|---|
| **OK** (green) | Online / reachable / T3 idle | `online`, `port <N>: reachable`, `idle · <M> projects` |
| **Active / Warning** (yellow) | T3 running active threads or needs credential | `<N> running · <M> projects`, `t3: needs credential` |
| **Down / Closed** (red) | TCP port closed or T3 down/unreachable | `port <N>: closed`, `t3 down`, `ssh unreachable` |
| **Inactive / N/A** (grey) | Machine offline or T3 absent/disabled | `offline`, `no t3` |

### Interactions, Keyboard, IPC, and CLI Access

- **Pointer**: Left-click the bar icon to open/close the popup; right-click to refresh immediately (`status.sh --no-cache` when closed, active tab + status when open); click the header refresh icon to force-refresh the active tab and badge.
- **Keyboard** (when the popup is open): `Escape` closes; `1`–`5`, `Left`/`Right`, `h`/`l`, or `Tab`/`Shift+Tab` switch tabs; `Up`/`Down` or `j`/`k` move row selection (or step daily bars in Traffic); `Return`/`Space` activates the selected row; `Shift+Return` promotes the selected Sentry issue; `r` refreshes.
- **IPC**: Control the widget from Hyprland keybindings or scripts via `omarchy-shell`:
  - `omarchy-shell slopops toggle` (`open`, `close`, `show`, `hide`)
  - `omarchy-shell slopops tab fleet` (accepts tab name or index `0`–`4`)
  - `omarchy-shell slopops refresh`
  - `omarchy-shell slopops status` (prints the current plain-text badge status)
- **Terminal / Screen-Reader CLI Access**: All underlying scripts (`scripts/t3envs list`, `scripts/status.sh`, `scripts/vercel.sh`, `scripts/sentry.sh`, `scripts/posthog.sh`, `scripts/issues.sh`) support `--help` and produce plain-text or JSON output directly in your terminal.

## Installation & Quickstart

Every credential is optional -- you can put SlopOps on your bar in one command with zero tokens and add API keys later.

### 1. Install the Plugin

**Option A -- Native Omarchy CLI (recommended):**

```bash
omarchy plugin add https://github.com/michaelmonetized/slopops.git --enable
```

`omarchy plugin add` clones into `~/.config/omarchy/plugins/slopops`, validates `manifest.json`, prompts to confirm and pick a bar section (default `right`; pass `--yes` for non-interactive installs), and enables the widget. Note that `omarchy plugin add` does not execute `install.sh`. You can also add the repository URL from the Omarchy menu via `Super + Space` > Setup > Plugins > Add Plugin.

**Option B -- Clone and run the idempotent local installer:**

```bash
git clone https://github.com/michaelmonetized/slopops.git
cd slopops
./install.sh
```

`./install.sh` validates the plugin, copies runtime files into `~/.config/omarchy/plugins/slopops`, creates `~/.config/slopops/secrets.env` (`chmod 600`) if none exists, and enables the widget on the bar. Re-running `./install.sh` updates files in place without overwriting your credentials. Run `./install.sh --help` for options (`--no-enable`, `--section <section>`, `--force`).

**Option C -- Verified release archive:**

Download the packaged plugin archive and `SHA256SUMS` from the [GitHub Releases](https://github.com/michaelmonetized/slopops/releases) page, verify the checksum, extract, and run the installer:

```bash
VERSION=v0.1.0
gh release download "$VERSION" --repo michaelmonetized/slopops -p "slopops-${VERSION}.tar.gz" -p SHA256SUMS
sha256sum -c --strict SHA256SUMS
tar -xzf "slopops-${VERSION}.tar.gz"
cd "slopops-${VERSION}"
./install.sh
```

### 2. Configure Optional Credentials

If you installed with Option B or C (`./install.sh`), `~/.config/slopops/secrets.env` was already created for you -- edit it directly. If you installed with Option A (`omarchy plugin add`), copy the template into `~/.config/slopops/secrets.env` with owner-only permissions (the guard skips copying if the file already exists):

```bash
install -d -m 700 ~/.config/slopops
[[ -e ~/.config/slopops/secrets.env ]] || install -m 600 ~/.config/omarchy/plugins/slopops/secrets.env.example ~/.config/slopops/secrets.env
```

Edit `~/.config/slopops/secrets.env` and fill in only the tokens for tabs you want (leave others blank). For the **Issues** tab and Sentry `+ issue` promotion, authenticate GitHub CLI once:

```bash
gh auth login
```

If you use Tailscale without T3 Code, disable the T3 probe so Fleet rows stay clean and fast:

```bash
omarchy bar set slopops t3Port 0 --json
```

### 3. Verify and Refresh

Right-click the SlopOps icon on your bar to pull fresh data immediately, or verify from a terminal:

```bash
omarchy plugin list
bash ~/.config/omarchy/plugins/slopops/scripts/status.sh
python3 ~/.config/omarchy/plugins/slopops/scripts/t3envs list   # pass --no-t3 if not using T3 Code
```

`omarchy plugin list` should include `slopops`, `status.sh` should print a single-line JSON summary (with `"creds"` showing which tokens are loaded), and `t3envs list` should print your Tailscale machine table.

## Requirements

- **Core**: [Omarchy](https://omarchy.org) (`omarchy-shell` / Quickshell), `bash`, `python3` (standard library only; no `pip` packages needed)
- **Fleet tab**: `tailscale` on `PATH`; optional `ssh` for remote quick shells and T3 Code probing; optional `python3` or Node 18+ on remote T3 hosts; terminal launcher (`xdg-terminal-exec`, `$TERMINAL`, `ghostty`, `alacritty`, `kitty`, or `foot`)
- **Issues tab and Sentry promotion**: GitHub CLI (`gh`) authenticated via `gh auth login`
- **Deploys, Sentry, and Traffic tabs**: HTTPS access and the respective API token in `~/.config/slopops/secrets.env`
- **Desktop notifications** (optional, for Sentry promotion): `omarchy-notification-send` or `notify-send`

## Update and Uninstall

If you installed via `omarchy plugin add`:

```bash
omarchy plugin update slopops
omarchy plugin remove slopops
```

Storing credentials in `~/.config/slopops/secrets.env` keeps `omarchy plugin update slopops` fast-forward clean and ensures your tokens survive `omarchy plugin remove slopops` (which deletes `~/.config/omarchy/plugins/slopops`).

If you installed via `./install.sh`:

```bash
# Update from a fresh pull:
git pull && ./install.sh

# Remove the plugin (preserves ~/.config/slopops/ and migrates any legacy plugin-dir secrets.env):
./uninstall.sh

# Remove the plugin AND delete local ~/.config/slopops/secrets.env and t3-mcp-token:
./uninstall.sh --purge
```

`./uninstall.sh` is idempotent (safe to run more than once). `--purge` removes only local credentials in `~/.config/slopops/`; any `t3-mcp-token` minted on remote tailnet hosts is left untouched.

## Configuration Reference

All widget settings live on the bar widget in `~/.config/omarchy/shell.json` and are set with `omarchy bar set slopops <key> <value>` (pass `--json` for `integer` keys so Omarchy stores a JSON number; omit `--json` for `string` keys). Inspect any setting with `omarchy bar get slopops <key>`.

| Key | Type | Default | Description |
|---|---|---|---|
| `refreshSeconds` | `integer` | `90` | Poll interval in seconds (clamped to `30`–`86400`; Traffic tab enforces a `300`s minimum to protect PostHog query budgets) |
| `fleetPorts` | `string` | `"22,5900"` | Comma-separated TCP ports (`1`–`65535`) probed on each online Tailscale device; empty string probes no TCP ports |
| `t3Port` | `integer` | `3773` | T3 Code status probe toggle: `0` hides the `t3` light and skips T3 probing; any positive integer enables live T3 MCP probing |
| `vercelTeamId` | `string` | `""` | Optional Vercel team ID (`team_...`). Overrides `VERCEL_TEAM_ID`; blank uses your personal Vercel account |
| `sentryOrg` | `string` | `""` | Sentry organization slug. Overrides `SENTRY_ORG` |
| `sentryUrl` | `string` | `""` | Sentry base URL for self-hosted instances. Overrides `SENTRY_URL`; blank falls back to `SENTRY_URL` or `https://sentry.io` |
| `posthogUrl` | `string` | `""` | PostHog base URL (e.g. `https://eu.posthog.com` or self-hosted). Overrides `POSTHOG_URL`; blank falls back to `POSTHOG_URL` or `https://us.posthog.com` |
| `issueRepo` | `string` | `""` | Target GitHub repository (`owner/repo`) where Sentry `+ issue` promotions create GitHub issues |
| `ghOwner` | `string` | `""` | GitHub user or organization login queried by the Issues tab; blank defaults to the authenticated `gh` user |

Example commands:

```bash
omarchy bar set slopops refreshSeconds 120 --json
omarchy bar set slopops fleetPorts "22,5900,3389"
omarchy bar set slopops t3Port 0 --json
omarchy bar set slopops vercelTeamId team_example
omarchy bar set slopops sentryOrg acme
omarchy bar set slopops sentryUrl https://sentry.selfhosted.example
omarchy bar set slopops posthogUrl https://eu.posthog.com
omarchy bar set slopops issueRepo owner/infra
omarchy bar set slopops ghOwner my-org
```

### Precedence Order

For settings that also have environment / `secrets.env` equivalents (`vercelTeamId`, `sentryOrg`, `sentryUrl`, `posthogUrl`), the first non-empty value wins:

1. Widget setting (`omarchy bar set slopops ...`)
2. Process environment variable
3. `${XDG_CONFIG_HOME:-$HOME/.config}/slopops/secrets.env`
4. Legacy `<plugin-dir>/secrets.env` (`~/.config/omarchy/plugins/slopops/secrets.env`)
5. Script built-in default (`https://api.vercel.com`, `https://sentry.io`, `https://us.posthog.com`)

## Credentials and Environment Variables

API credentials are read from plain `KEY=VALUE` files by `scripts/_env.sh` without executing shell code (only allowlisted SlopOps keys are loaded, values are never expanded as shell variables, and tokens are passed to Python via environment variables -- never on CLI command lines visible in `ps`).

**Never place API tokens in widget settings, `shell.json`, or `manifest.json`, and never commit `secrets.env`.** Keep credential directories `chmod 700` and credential files `chmod 600`.

| Variable / Credential | Where It Is Read From | Required Scope / Purpose |
|---|---|---|
| `VERCEL_TOKEN` | Process env > `~/.config/slopops/secrets.env` > `<plugin-dir>/secrets.env` | Vercel API token for Deploys tab & badge; prefer a team-scoped read token with an expiry |
| `VERCEL_TEAM_ID` | Same as above (overridden by `vercelTeamId`) | Optional default Vercel team ID |
| `VERCEL_API_URL` | Same as above | Optional Vercel API base URL override (default `https://api.vercel.com`) |
| `SENTRY_TOKEN` | Same as above | Sentry internal integration / API token (`project:read`, `event:read`, `org:read`) |
| `SENTRY_ORG` | Same as above (overridden by `sentryOrg`) | Sentry organization slug |
| `SENTRY_URL` | Same as above (overridden by `sentryUrl`) | Optional self-hosted Sentry base URL (default `https://sentry.io`) |
| `POSTHOG_KEY` | Same as above | PostHog Personal API Key (`project:read`, `query:read`); Traffic tab queries up to 12 projects with a 5-minute refresh floor to respect PostHog Cloud ClickHouse read budgets |
| `POSTHOG_URL` | Same as above (overridden by `posthogUrl`) | Optional PostHog base URL (default `https://us.posthog.com`; use `https://eu.posthog.com` for EU Cloud) |
| GitHub CLI auth | Managed by `gh` (`~/.config/gh/hosts.yml`, keyring, or `GH_TOKEN`) | Used by Issues tab (`gh search issues`) and Sentry `+ issue` promotion (`gh issue list` / `gh issue create`) |
| T3 MCP client token | `${XDG_CONFIG_HOME:-$HOME/.config}/slopops/t3-mcp-token` (`0600`) on each probed machine | Read-only `orchestration:read` session (`subject: mcp-client`, 90d TTL) for optional Fleet T3 status |
| `T3ENVS_NO_MINT` | Process env | Set `1` to disable automatic `t3-mcp-token` minting (reports `t3: needs credential` instead) |
| `T3CODE_HOME` | Process env | Overrides `~/.t3` when reading `userdata/server-runtime.json` |
| `XDG_CONFIG_HOME` | Process env | Base directory for `slopops/secrets.env` and `slopops/t3-mcp-token` (default `~/.config`) |
| `XDG_STATE_HOME` | Process env | Base directory for `slopops/` promotion dedup locks/records (default `~/.local/state`) |
| `XDG_CACHE_HOME` | Process env | Fallback directory for short-lived `0600` status/login caches when `XDG_RUNTIME_DIR` is unavailable (default `~/.cache`) |
| `XDG_RUNTIME_DIR` | Process env | Primary per-user `0700` directory for short-lived `slopops/` caches |
| `SLOPOPS_PLUGIN_DIR` | Process env (`install.sh` / `uninstall.sh`) | Overrides plugin install path (default `$HOME/.config/omarchy/plugins/slopops`, matching Omarchy's plugin registry) |
| `TERMINAL` | Process env | Fallback terminal emulator for Fleet quick shell when `xdg-terminal-exec` is unavailable |

## Tailscale Fleet, SSH Quick Shell, and T3 Code

The Fleet tab runs `scripts/t3envs`. Machines come from `tailscale status --json` (mobile OS devices are skipped). TCP port reachability (`fleetPorts`) runs in parallel with optional T3 Code probing.

When `t3Port` is non-zero, each online machine is queried for its T3 Code status through **that machine's own loopback T3 MCP server** (`<origin>/mcp`, loopback origin read from `~/.t3/userdata/server-runtime.json`; tools `t3_environment_read`, `t3_project_list`, `t3_thread_list`). Because T3 binds loopback, remote probes run over `ssh -T -o BatchMode=yes -o ForwardAgent=no -o ForwardX11=no -o ClearAllForwardings=yes` (and locally for the current machine) -- nothing new is exposed on the tailnet.

Clicking an online row launches a quick shell via `xdg-terminal-exec`, `$TERMINAL`, `ghostty`, `alacritty`, `kitty`, or `foot` (`ssh -t -- <machine>`, or a local login shell for this machine).

```bash
scripts/t3envs list                     # formatted table
scripts/t3envs list --json              # JSON payload read by FleetTab.qml
scripts/t3envs shell devbox             # ssh in here
scripts/t3envs shell devbox my-app      # ssh in and cd to that T3 project's workspace
scripts/t3envs open workstation         # same, in a new terminal window
```

- **Credential**: A read-only MCP client session (`orchestration:read`, subject `mcp-client`) cached per machine at `~/.config/slopops/t3-mcp-token` (`0600`). When missing or rejected, the probe mints one once with `t3 auth session issue --scope orchestration:read --subject mcp-client --ttl 90d --token-only`. Pass `--no-mint` or set `T3ENVS_NO_MINT=1` to report `t3: needs credential` without minting.
- **SSH target fallback**: The validated Tailscale hostname is tried first (honoring `~/.ssh/config` `Host` entries), then the tailnet IP. Remote T3 probes require `python3` on the target, or Node 18+ on macOS where `python3` is only the Xcode stub.
- **Disabling T3 probing**: Run `omarchy bar set slopops t3Port 0 --json` to hide the `t3` column and skip SSH T3 probes altogether.

## Troubleshooting

- **Plugin not showing up on the bar**: Run `omarchy plugin validate ~/.config/omarchy/plugins/slopops`, then `omarchy-shell shell rescanPlugins` and `omarchy plugin enable slopops`.
- **Changes did not reload**: Run `omarchy-shell shell reloadPlugins`.
- **Tab shows missing token or auth error**: Verify `~/.config/slopops/secrets.env` is `chmod 600` and test the fetcher directly:
  - `bash ~/.config/omarchy/plugins/slopops/scripts/vercel.sh`
  - `bash ~/.config/omarchy/plugins/slopops/scripts/sentry.sh`
  - `bash ~/.config/omarchy/plugins/slopops/scripts/posthog.sh`
  - `bash ~/.config/omarchy/plugins/slopops/scripts/issues.sh`
  - `bash ~/.config/omarchy/plugins/slopops/scripts/status.sh --no-cache`
- **Sentry `+ issue` says `Set issueRepo first`**: Run `omarchy bar set slopops issueRepo owner/repo` and confirm `gh auth status` succeeds.
- **Fleet shows `ssh unreachable` on machines without T3 Code**: Disable T3 probing with `omarchy bar set slopops t3Port 0 --json`.

## Local CI & Contributing

SlopOps runs all verification checks locally — no GitHub Actions or cloud CI runners required:

```bash
./scripts/ci-local.sh           # full local verification (fail-closed gitleaks + installed tools)
./scripts/ci-local.sh --strict  # also require omarchy, Qt6 qmllint, node, quickshell, and forbid --skip-gitleaks
```

If you optionally run local builds through a local `fleet-ci` runner, `run-ci.sh` auto-discovers `scripts/ci-local.sh` directly with no `--script` override needed:

```bash
FLEET_CI_STRICT=1 ~/Projects/fleet-ci/run-ci.sh --no-pull ~/Projects/slopops
```

The script checks zero symlinks, Bash syntax (`bash -n` and optional `shellcheck`), Python syntax (`py_compile`), Omarchy manifest validation (`omarchy plugin validate`), Qt6 QML syntax (`qmllint`), the full `unittest` suite (including `lib.js` via Node and headless Quickshell runtime checks), and `gitleaks` secret scanning. See [CONTRIBUTING.md](CONTRIBUTING.md) for the complete local CI guide, pre-commit hygiene checklist, and local release procedure.

## Files

- `manifest.json` -- Omarchy plugin manifest and per-widget settings schema
- `Ops.qml` -- bar icon, status badge, keyboard-accessible popup, and `ShellIpc` handler
- `lib.js` -- shared QML formatting, path/URL validation, and badge state helpers
- `bits/` -- reusable QML row (`LineRow.qml`) and status indicator (`StatusLight.qml`) components
- `tabs/` -- one QML view per tab (`FleetTab.qml`, `DeploymentsTab.qml`, `SentryTab.qml`, `TrafficTab.qml`, `IssuesTab.qml`)
- `scripts/_env.sh` -- safe allowlisted `secrets.env` loader and shim-bypass `python3` resolver (pure bash, no shell execution)
- `scripts/_http.py` -- shared stdlib HTTP/1.1 keep-alive pooled client, redirect/origin guards, and bounded per-UID cache helper
- `scripts/*.sh` -- JSON data fetchers (`vercel.sh`, `sentry.sh`, `posthog.sh`, `issues.sh`, `status.sh`, `fleet.sh` back-compat shim) and Sentry-to-GitHub promoter (`promote.sh`)
- `scripts/t3envs` -- Tailscale fleet inspector, live T3 Code MCP probe, and quick-shell launcher
- `scripts/ci-local.sh` -- local CI runner (symlinks, Bash/Python syntax, `omarchy plugin validate`, Qt6 `qmllint`, `unittest`, and `gitleaks`)
- `install.sh`, `uninstall.sh` -- idempotent local installer and uninstaller
- `secrets.env.example` -- credential template (never commit real `secrets.env`)
- `tests/test_slopops.py` -- stdlib unit, install/uninstall, config-parity, and QML regression tests
- `tests/test-ci-local.sh` -- offline R2 regression test suite for `scripts/ci-local.sh`
- `CONTRIBUTING.md` -- local CI workflow, contributor hygiene, and maintainer release procedure
- `.github/workflows/ci.yml`, `.github/dependabot.yml` -- disabled legacy GitHub Actions workflow (superseded by local CI via `scripts/ci-local.sh`) and Dependabot config
- `docs/preview.png` -- synthetic-data headless popup preview image used in documentation
- `docs/social-preview.png` -- deterministic `1280x640` synthetic GitHub Social Preview banner
- `drafts/` -- release notes and maintainer publish checklists

## License

[MIT License](LICENSE)
