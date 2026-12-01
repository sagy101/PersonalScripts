---
name: windows-laptop
description: Use when a task needs Windows (PowerShell, Git for Windows, CRLF or path behaviour, the native Windows claude.exe) or a second Linux machine (a clean Ubuntu in WSL), or when this Mac is short on CPU, RAM or disk and heavy work — builds, test suites, parallel agents — could run elsewhere. Drives the user's Windows laptop over SSH: Claude agents on litellm/sub1/sub2 in WSL or native Windows, PowerShell, and WSL bash.
---

# Windows laptop

The user's Windows 11 laptop (20 cores, 32 GB, SSH alias `win`) runs commands and Claude
agents for you. All tools below are on PATH; each opens the shared SSH connection itself.

## Pick the tool

| Need | Command |
|---|---|
| A Claude agent there, answer back here | `claude-remote <litellm\|sub1\|sub2> [--win] [--cwd DIR] -p "task"` |
| A long-running agent that outlives this call | `claude-remote <profile> [--win] --session NAME -p "task"` (a tab in the laptop's herdr) |
| PowerShell on Windows | `remote-ps 'script'` or `remote-ps < file.ps1` |
| Bash in WSL Ubuntu | `remote-wsl 'script'` (stdin passes through: `cat f \| remote-wsl 'wc -l'`) |
| Should I offload? | `remote-load` — CPU, RAM, disk, agents for Mac and laptop |
| This repo's current state over there | `remote-sync [--win] [NAME]` → prints the path for `--cwd` |
| Browser test (headless Edge, works while locked) | `remote-py < test.py` |
| See the laptop's screen | `remote-screen` → PNG path on this Mac (Read it) |
| Click / type on its screen — **user approves each time** | `remote-input --goal "…" --why-not-cli "…" --window "Title" ACTION` |

- **WSL vs `--win`:** WSL = Linux (`~/CascadeProjects/<repo>`). `--win` = native Windows
  `claude.exe` working in `%USERPROFILE%\CascadeProjects\<repo>` (WSL path `~/winhome/…`).
  `<repo>` = the work repo's folder, `$CLAUDE_REMOTE_REPO_DIR` on this Mac.
- **Profiles:** same accounts and quotas as on this Mac. If sub1/sub2 say "hit your limit", use litellm.
- `remote-ps` stops at the first PowerShell error (readable text, exit 1); add
  `-ErrorAction SilentlyContinue` only where one is expected. Native programs' stderr (uv, git,
  pip progress) passes through as text and does not stop it.
- **Long input goes on stdin.** Every call crosses cmd.exe (8191 characters): about 5 KB of
  prompt for `claude-remote`, 6 KB of bash, 3 KB of PowerShell — over that the tools refuse
  with a hint. Use `claude-remote … -p < prompt.txt`, `remote-wsl 'bash -s' < script.sh`, or
  copy a `.ps1` over and run it.
- **Junctions don't work on native Windows** (error 448, "untrusted mount point"): SSH-launched
  processes enforce Windows' redirection trust, so junctions a non-admin created can't be
  followed. Tools that link (e.g. `uv` managed Python) fail; point them at a real path instead,
  e.g. `uv venv --python <path\to\python.exe> --no-python-downloads`. WSL is unaffected.

## Should I offload?

Run `remote-load`. Offload when this Mac's load is above its core count, RAM free is under
~20%, or disk is under ~15 GB, and the laptop has headroom. Otherwise stay local: the hop
costs a few seconds per call, and the laptop's files are separate from the Mac's.

## Work on code there

1. `path=$(remote-sync [--win] [NAME])` inside the repo. It copies your commits **and**
   uncommitted/untracked edits into a fresh worktree, without pushing. One worktree per task.
   - The worktree's HEAD is **merge-base(HEAD, origin/main)**, not your HEAD; everything you
     changed since then sits on top as uncommitted changes, so `git diff` there = your whole change.
   - Untracked files that look like secrets (`.env*`, keys, `*credentials*.json`, …) are
     never copied; it lists them on stderr.
   - It prints a WSL path (`~/wt/NAME`, or `~/winhome/wt/NAME` for `--win`). The Windows form
     of a `--win` path is `$env:USERPROFILE\wt\NAME`.
2. Run in it: `claude-remote sub1 [--win] --cwd "$path" -p "…"`, `remote-wsl "cd $path && make test"`,
   or for `--win`: `remote-ps 'git -C "$env:USERPROFILE\wt\NAME" status'`. In PowerShell use
   absolute paths — .NET calls resolve relative paths against the SSH home, not your `cd`.
3. Bring changes back as a patch: `remote-wsl "cd $path && git diff" | git apply`
   (for `--win`: `remote-ps 'git -C "$env:USERPROFILE\wt\NAME" diff' | git apply`).
- **Whole history / all branches** (e.g. scanning every blob): the laptop's clone holds only
  GitHub's branches and goes stale between syncs (`remote-sync` fetches first; a bare
  `remote-wsl` on the clone does not). For everything this Mac has, stream it — nothing is
  written to the Mac's disk: `git bundle create - --all | remote-wsl 'mkdir -p ~/wt/NAME && cat > ~/wt/NAME/all.bundle'`,
  then `remote-wsl 'git clone -q --bare ~/wt/NAME/all.bundle ~/wt/NAME/repo.git'`.
4. Clean up when done:
   - WSL: `remote-wsl "git -C ~/CascadeProjects/<repo> worktree remove --force $path"`
   - `--win`: `remote-ps 'git -C "$env:USERPROFILE\CascadeProjects\<repo>" worktree remove --force "$env:USERPROFILE\wt\NAME"'`

## Browser, screen and input — in this order of preference

1. **Command line** (`remote-ps`, `remote-wsl`) whenever the job can be done without a screen.
2. **Headless browser** for web UIs: `remote-py < test.py` runs Windows Python with Playwright
   1.49 against the installed Edge; works while the laptop is locked.
   ```python
   import os
   from playwright.sync_api import sync_playwright
   with sync_playwright() as p:
       b = p.chromium.launch(channel="msedge", headless=True)
       pg = b.new_page(); pg.goto("https://example.com"); print(pg.title())
       pg.screenshot(path=os.path.expandvars(r"%USERPROFILE%\agent-box\shot.png")); b.close()
   ```
   Fetch files back byte-for-byte: `remote-wsl 'cat ~/winhome/agent-box/shot.png' > shot.png`.
3. **The real desktop**, only when the user is present — the laptop auto-locks after 15 min idle
   (company policy; never try to change that) — and only when 1 and 2 truly can't do it (a native app, a UAC/installer
   dialog, something only visible on screen):
   - `remote-screen` — free to use; prints the coordinate space on stderr. While the laptop is
     **locked** the image is black and says `LOCKED`.
   - `remote-input` — **needs the user's approval for every goal.** It pops a dialog on the
     user's Mac showing your `--goal` (what the session is trying to achieve) and
     `--why-not-cli` (why 1 and 2 can't do it). Write both honestly and specifically; the user
     decides on them. A time-window approval covers only your session and that exact goal.
   - **One agent at a time:** the first approved session holds the desktop; others get exit 6
     at once (no dialog) naming the holder and until when. Wait and retry later, or tell the
     user — don't loop. The lease ends 3 min after the holder's last input; when you're done,
     free it right away: `remote-input --release`.
   - `--window "Title"` is required: the window under the point (clicks) or the focused
     window (typing/keys) must have that text in its title, checked before the dialog and
     again right before acting; otherwise exit 5 and nothing is sent. Windows move — take a
     fresh `remote-screen` and pass the real title. Deny = exit 4 (also after 2 min unanswered) — stop and tell the user;
     don't retry in a loop. Locked = exit 3 — ask the user to unlock or connect via Remote Desktop.
   - Actions: `click X Y`, `doubleclick X Y`, `rightclick X Y`, `move X Y`, `scroll N`,
     `type TEXT`, `key KEYS` (SendKeys: `{ENTER}`, `{TAB}`, `^l`, `%{F4}`). Take a
     `remote-screen` before and after; click into a field before typing.
   - Before clicking, `remote-screen` and aim at what is actually on top; never type into a
     console window — it may be another agent's run.
   - **Never** send mouse/keyboard input any other way (SendKeys or user32 via `remote-ps`,
     AutoHotkey, …): that would bypass the user's approval.

## Talk to a remote agent

| Pattern | How |
|---|---|
| One-shot | `-p "…"` → final answer on stdout |
| Live, two-way | `-p --input-format stream-json --output-format stream-json --verbose`: read its events, write more user messages to its stdin |
| Follow up later | `-p --output-format json` → `.session_id`, then `-p --resume <id> "…"` (same profile and mode) |
| herdr session | read: `ssh win '%USERPROFILE%\agent-box\herdr.cmd pane read <pane> --lines 40'` |

A laptop agent cannot call back to this Mac; it only answers on its output. Keep reading it.

## Limits

- **Capacity:** `claude-remote` exits 75 (with the reason) when the laptop has < 4 GB RAM free,
  CPU > 85%, or 16 agents running. Wait and retry later; ask the user before raising the
  backstop with `CLAUDE_REMOTE_MAX`.
- **Touch ID:** the first connection after ~24 h idle (or after the Mac slept / changed network)
  waits for the user's 1Password approval. If a call hangs at the start, tell the user.
- **Size:** one call carries ~5 KB of prompt, ~6 KB of bash or ~3 KB of PowerShell (cmd.exe's
  8191-character limit); send anything bigger on stdin.
- **Sandboxed shells can't reach it** (network + the 1Password agent socket).
- **Secrets:** never put one in a command line; the laptop has its own credentials.

## When it fails

| Symptom | Meaning | Do |
|---|---|---|
| `cannot reach 'win'` / timeout | laptop asleep, off GlobalProtect, or its address moved | Tell the user; don't retry in a loop |
| Hangs before any output | waiting for Touch ID | Tell the user to approve 1Password |
| `exit 75` | laptop busy (RAM / CPU / agent backstop — the reason is printed) | Wait, check `remote-load` |
| `remote-input` exit 3 / 4 / 5 / 6 | locked / user denied / wrong window / another agent has the desktop | Ask user to unlock / stop / fresh `remote-screen` / wait |
| `Permission denied (publickey)` | key/user config broke | Tell the user — don't edit SSH config |
| `hit your weekly limit` | that subscription is exhausted | Use another profile |

## Don't

- Change the laptop's SSH, power, firewall or WSL settings, its scheduled tasks (`sshd-user`,
  `herdr-server`, `stay-awake`), or sign it out — ask the user. Signing out stops SSH until they log back in.
- Delete or rewrite anything outside your own `~/wt/<NAME>` worktree.
- Push or open PRs from the laptop unless the user asked for it.
