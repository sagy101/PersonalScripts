# claude-profiles

Shell functions for running Claude Code against different LLM backends
(LiteLLM, AWS Bedrock, Anthropic subscription) with easy switching.

## What it does

- **`claude-litellm`** — Routes through a LiteLLM proxy. Auto-detects headroom.
- **`claude-sub1` / `claude-sub2`** — Two separate Anthropic subscription accounts.
- **`claude-bedrock-<profile>`** — One command per AWS profile in `~/.aws/config`, with automatic SSO login.
- **`claude-profiles`** — Lists all available profiles.

Each profile gets its own `CLAUDE_CONFIG_DIR` for auth isolation, but shares
settings, hooks, statusline, plugins, and session history from `~/.claude`.

## Setup

Add to `~/.zshrc`:

```bash
export CLAUDE_CODE_LITELLM_URL="https://your-litellm-proxy"
export CLAUDE_CODE_LITELLM_KEY="sk-your-key"
source ~/PersonalScripts/claude-profiles/claude-profiles.sh
```

## Remote agents (Windows laptop: WSL + native Windows)

Agents run on a Windows box — in WSL Ubuntu, or as native Windows `claude.exe` — and you start them from the Mac.

1. On Windows, one line in an **elevated** PowerShell (run it again after the reboot it asks for):
   ```powershell
   irm https://raw.githubusercontent.com/sagy101/PersonalScripts/main/claude-profiles/remote/windows-setup.ps1 -OutFile $env:TEMP\ws.ps1; powershell -ExecutionPolicy Bypass -File $env:TEMP\ws.ps1
   ```
   It installs WSL, OpenSSH (Mac key from `remote/mac.pub`, plus the restart-alert key `remote/monitor.pub`;
   `claude-remote` hops into WSL via `wsl.exe`), no sleep on AC, screen off after 1 min, a stay-awake helper (Modern
   Standby would otherwise drop SSH once the screen is off), an "Agent mode" shortcut (Ctrl+Alt+K: check SSH is up,
   then lock), a herdr server at logon (sshd, herdr and stay-awake restart within 5 min if they die), Remote Desktop, Git + gh + Claude Code, clones your work repo to `C:` (optional: set `$env:BOX_REPO='<owner>/<repo>'`, and `$env:BOX_REPO_DIR` if the folder name differs, before the line above), then runs `remote/wsl-setup.sh`.
   You only: create the Ubuntu user, one `gh` browser login, paste the LiteLLM URL/key, and run `claude setup-token`
   for sub1 and sub2 (long-lived, ~1 year; shared by the WSL and Windows runs). It ends by probing all 6 combinations.
2. On the Mac, `~/.ssh/config` (the key lives in 1Password, item "win-agent-box"; `remote/mac.pub` is its public half,
   and the box's sshd is key-only):
   ```
   Host win
     HostName <windows-name>
     User <windows-user>
     IdentityFile ~/.ssh/win_agent_box.pub   # selects the 1Password key
     IdentitiesOnly yes
     ControlMaster auto                      # one Touch ID approval…
     ControlPath ~/.ssh/cm-%r@%h-%p
     ControlPersist 24h                      # …then sub-agents reuse it until 24h idle
   ```
   and, in your shell profile, the folder `claude-remote` starts in by default:
   `export CLAUDE_REMOTE_REPO_DIR=<the BOX_REPO_DIR folder>`

```bash
claude-remote sub2 -p "review the diff"               # headless sub-agent in WSL, output here
claude-remote sub2 --win -p "review the diff"         # same, native Windows claude.exe (C: clone)
claude-remote litellm                                 # interactive, in this terminal
claude-remote sub1 --session rev1 --cwd '~/x'         # persistent herdr session there (quote the ~)
ssh -t win 'agent-box\herdr.cmd'                      # watch / attach to those (the box's Windows herdr, workspace "agents")
remote-ps 'Get-Service | ? Status -eq Running'       # any PowerShell on the box (stops at first error, exit 1)
remote-wsl 'cd ~/CascadeProjects/<repo> && git status' # any bash in the box's WSL; stdin passes through
```
Scripts travel base64-encoded in one command line (~10 KB PowerShell / ~24 KB bash max); pipe bigger payloads via stdin.
Lock the box with Win+L; never sign out (that stops the herdr server). Desktop fallback: Remote Desktop.

**Restart / unreachable alerts** — `bin/remote-watch` runs hourly on the Mac (launchd,
`~/Library/LaunchAgents/local.remote-watch.plist`) and shows an alert dialog when Windows
Update wants a restart (daily reminder until done), when the box stops answering for an hour (it may
have restarted and be waiting for a sign-in), and when it is back. It stays silent while the Mac is off
the networks that reach the box (`REMOTE_WATCH_NET`, set in the plist). It logs in with a separate key
(`~/.ssh/win_monitor_ed25519`, no 1Password prompt) that the box's `authorized_keys` pins to
`agent-box\watch-status.ps1` (`remote/watch-status.ps1`) with `restrict,command=`. Test: `tests/remote-watch.test.sh`.
