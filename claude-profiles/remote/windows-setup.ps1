# Windows half of the remote agent box. One line in an ELEVATED PowerShell:
#   irm https://raw.githubusercontent.com/sagy101/PersonalScripts/main/claude-profiles/remote/windows-setup.ps1 -OutFile $env:TEMP\ws.ps1; powershell -ExecutionPolicy Bypass -File $env:TEMP\ws.ps1
# First run installs WSL and asks for a reboot; run the same line again after it.
# Optional, before that line: $env:BOX_REPO = '<owner>/<repo>' clones your work repo, and
# $env:BOX_REPO_DIR = '<folder>' names its folder under CascadeProjects (default: the repo name).
#
# Result: sshd on :22 run as you by a logon task (default cmd shell; claude-remote calls wsl.exe itself;
# Mac key from remote/mac.pub, plus the Mac's restart-alert key remote/monitor.pub pinned to one status
# script), never sleeps on AC, screen off after 1 min, a stay-awake helper so Modern Standby can't drop
# SSH once the screen is off, lid does nothing, an "Agent mode" desktop shortcut (Ctrl+Alt+K) that checks
# SSH is up and locks, a herdr server started at logon (sshd, herdr and stay-awake each restart within
# 5 min if they die), Remote Desktop on, Git + gh + native Claude Code, your work repo
# ($env:BOX_REPO) cloned to %USERPROFILE%\CascadeProjects — then it runs wsl-setup.sh inside Ubuntu.
# Re-runnable: every step skips what is already done.
$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'  # else `wsl -l` prints UTF-16 and the Ubuntu check never matches
$raw = 'https://raw.githubusercontent.com/sagy101/PersonalScripts/main/claude-profiles/remote'
function Update-Path { $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') }
# Each logon task also gets this trigger: a no-op while the task runs (MultipleInstances defaults to
# IgnoreNew), a restart within 5 min if its process died (sshd once did, cause unknown).
function New-RestartTrigger { New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) }

# 1. WSL + Ubuntu. (Store WSL ships no bash.exe — only the distro list counts.)
$distros = (wsl.exe -l -q) -replace "`0", ''  # strip UTF-16 NULs if WSL_UTF8 is ignored
if (-not ($distros -match '^Ubuntu')) {
  wsl.exe --install -d Ubuntu
  Write-Host 'Reboot, open Ubuntu once to create your Linux user, then run the same line again.'
  exit 0
}

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw 'winget missing: install "App Installer" from the Microsoft Store, then re-run.' }

# 2. OpenSSH server (default cmd shell): key-only logins, exactly the Mac key.
#    Microsoft's Win32-OpenSSH MSI via winget, not Add-WindowsCapability: corporate
#    update servers often lack that package (NotPresent, DownloadSize 0) and it hangs.
if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
  winget install --id Microsoft.OpenSSH.Preview -e --silent --accept-package-agreements --accept-source-agreements
  if ($LASTEXITCODE -ne 0) { throw "winget could not install OpenSSH (exit $LASTEXITCODE)" }
}
# Our own named rule (a duplicate of the MSI's, if it made one, is harmless).
if (-not (Get-NetFirewallRule -Name sshd-agent-box -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -Name sshd-agent-box -DisplayName 'OpenSSH Server (agent box)' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow | Out-Null
}
New-Item -ItemType Directory -Force "$env:USERPROFILE\agent-box" | Out-Null
$sshdExe = (Get-CimInstance Win32_Service -Filter "Name='sshd'").PathName.Trim('"')
$cfg = "$env:ProgramData\ssh\sshd_config"
if (-not (Test-Path $cfg)) { Start-Service sshd; Start-Sleep 3 }  # first start writes sshd_config + host keys
$macKey = (Invoke-RestMethod "$raw/mac.pub").Trim()
# The Mac's restart-alert check (bin/remote-watch) logs in with its own key, pinned by restrict,command=
# to one status script: no shell, no forwarding, no other command.
$status = "$env:USERPROFILE\agent-box\watch-status.ps1"
Invoke-RestMethod "$raw/watch-status.ps1" -OutFile $status
$monitorKey = "restrict,command=`"powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $status`" " + (Invoke-RestMethod "$raw/monitor.pub").Trim()
# Admin accounts read administrators_authorized_keys (ACL'd to Administrators+SYSTEM), not ~/.ssh.
# Overwritten, not appended: a rotated mac.pub must also revoke the old key.
$keys = "$env:ProgramData\ssh\administrators_authorized_keys"
Set-Content -Path $keys -Value @($macKey, $monitorKey) -Encoding ascii
icacls.exe $keys /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null
# …and the per-user file: on this corp domain the admin file alone did not get the key accepted.
$me = "$env:USERDOMAIN\$env:USERNAME"
New-Item -ItemType Directory -Force "$env:USERPROFILE\.ssh" | Out-Null
Set-Content -Path "$env:USERPROFILE\.ssh\authorized_keys" -Value @($macKey, $monitorKey) -Encoding ascii
icacls.exe "$env:USERPROFILE\.ssh\authorized_keys" /inheritance:r /grant "${me}:F" /grant 'SYSTEM:F' | Out-Null
# No passwords: nobody on the network can guess their way into this admin account.
# First line, because sshd keeps the first value of a keyword (the default file ends in a Match block).
if (-not (Select-String -Path $cfg -Pattern '^PasswordAuthentication no' -Quiet)) {
  Set-Content -Path $cfg -Value (@('PasswordAuthentication no') + (Get-Content $cfg)) -Encoding ascii
}
# The Mac multiplexes every claude-remote / remote-* call over ONE connection; the default
# of 10 sessions per connection would fail the 11th parallel call.
if (-not (Select-String -Path $cfg -Pattern '^MaxSessions ' -Quiet)) {
  Set-Content -Path $cfg -Value (@('MaxSessions 64') + (Get-Content $cfg)) -Encoding ascii
}
& $sshdExe -t
if ($LASTEXITCODE -ne 0) { throw "sshd_config is invalid: $cfg" }
# Shell = nowin-shell.exe: sshd runs in the desktop session (below), where every command's
# cmd.exe would get a VISIBLE console window that steals focus. This tiny GUI stub starts
# cmd.exe with CREATE_NO_WINDOW and passes stdin/stdout/exit code through. Built here with
# the .NET Framework compiler that ships with Windows. Read per new SSH connection.
Invoke-RestMethod "$raw/nowin-shell.cs" -OutFile "$env:USERPROFILE\agent-box\nowin-shell.cs"
& "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /optimize `
  /out:"$env:USERPROFILE\agent-box\nowin-shell.exe" "$env:USERPROFILE\agent-box\nowin-shell.cs"
if ($LASTEXITCODE -ne 0) { throw 'compiling nowin-shell.exe failed' }
if (-not (Test-Path HKLM:\SOFTWARE\OpenSSH)) { New-Item -Path HKLM:\SOFTWARE\OpenSSH | Out-Null }
New-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -Value "$env:USERPROFILE\agent-box\nowin-shell.exe" -PropertyType String -Force | Out-Null
New-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShellCommandOption -Value '/c' -PropertyType String -Force | Out-Null
# Run sshd as YOU (logon task), not as the SYSTEM service. The service must log
# a domain account on without a password (S4U), which this corp domain refuses (Security
# 4625, 0xC0000064 → every session reset right after auth); an S4U session also could not
# reach Credential Manager (gh/git) or WSL. Non-SYSTEM sshd can only log in this one user — all we need.
Stop-Service sshd -ErrorAction SilentlyContinue
Set-Service sshd -StartupType Disabled
Get-Process sshd -ErrorAction SilentlyContinue | Stop-Process -Force  # a previous run's listener holds :22
# The task's sshd runs unelevated (RunLevel Highest notwithstanding): it cannot read the
# SYSTEM/Admins-only host key ("no hostkeys available"). Give it its own copy — the SAME key,
# so the fingerprint the Mac pinned stays valid — and read access to the admin key list.
$hostKey = "$env:USERPROFILE\agent-box\ssh_host_ed25519_key"
Copy-Item "$env:ProgramData\ssh\ssh_host_ed25519_key" $hostKey -Force
icacls.exe $hostKey /setowner $me | Out-Null
icacls.exe $hostKey /inheritance:r /grant "${me}:F" /grant 'SYSTEM:F' | Out-Null
icacls.exe $keys /grant "${me}:R" | Out-Null
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
  -Argument "-NoProfile -WindowStyle Hidden -Command & '$sshdExe' -D -h '$hostKey' -E '$env:USERPROFILE\agent-box\sshd.log'"
  # -D: outside the service sshd otherwise "daemonizes" = exits. -E: log to a file (the hidden window swallows errors).
$principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
$trigger = @((New-ScheduledTaskTrigger -AtLogOn -User $me), (New-RestartTrigger))
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'sshd-user' -Action $action -Principal $principal -Trigger $trigger -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName 'sshd-user'
foreach ($i in 1..15) { if (Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue) { break }; Start-Sleep 1 }
if (-not (Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue)) {
  Get-Content "$env:USERPROFILE\agent-box\sshd.log" -Tail 20 -ErrorAction SilentlyContinue
  throw "sshd-user task started but nothing listens on :22 (task result $((Get-ScheduledTaskInfo sshd-user).LastTaskResult); log above)"
}

# 3. Power: awake forever on AC, screen off after 1 min, lid = do nothing.
powercfg /change standby-timeout-ac 0
powercfg /change hibernate-timeout-ac 0
powercfg /change monitor-timeout-ac 1
powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 0
powercfg /setactive SCHEME_CURRENT

# 3b. "Agent mode": desktop shortcut, hotkey Ctrl+Alt+K. Starts the box's tasks, waits for SSH on :22,
#     then locks; the screen goes off by itself after 1 min (step 3). Win+L alone also works.
#     The shortcut keeps its old name, so a re-run replaces it instead of adding a second one.
$box = "$env:USERPROFILE\agent-box"
New-Item -ItemType Directory -Force $box | Out-Null
Set-Content -Path "$box\lock-screen-off.ps1" -Value @'
# Agent mode: make sure SSH, herdr and stay-awake are up, then lock. The lock screen turns the display off by itself.
# If SSH is not listening, stay unlocked and say so. Do NOT force the display off (SC_MONITORPOWER):
# that enters Modern Standby like the power button and drops SSH even with stay-awake running (tested 2026-11-30).
foreach ($n in 'sshd-user','herdr-server','stay-awake') { Start-ScheduledTask -TaskName $n }
$deadline = (Get-Date).AddSeconds(15)
do {
  Start-Sleep -Seconds 1
  $ok = Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue
} until ($ok -or (Get-Date) -gt $deadline)
if (-not $ok) {
  Add-Type -AssemblyName PresentationFramework
  [System.Windows.MessageBox]::Show("SSH is not listening on port 22, so agent mode was NOT entered.`nCheck the sshd-user scheduled task.", "Agent mode") | Out-Null
  exit 1
}
Add-Type -Namespace AgentBox -Name User32 -MemberDefinition @"
[DllImport("user32.dll")] public static extern bool LockWorkStation();
"@
[AgentBox.User32]::LockWorkStation() | Out-Null
'@
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut("$([Environment]::GetFolderPath('Desktop'))\Agent mode (lock + screen off).lnk")
$lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$box\lock-screen-off.ps1`""
$lnk.Hotkey = 'CTRL+ALT+K'
$lnk.Save()

# 3c. stay-awake: once the display is off the box enters Modern Standby, which pauses sshd and lets new
#     connections time out. A system-required request while on AC keeps it reachable (tested
#     2026-11-30); on battery it lets go, so a laptop in a bag still sleeps.
Set-Content -Path "$box\stay-awake.ps1" -Value @'
# Keeps SSH reachable with the screen off while on AC power: without this request, Modern Standby
# pauses the box and new connections time out (tested 2026-11-30). Battery behaviour is untouched.
# Started at logon (and re-started within 5 min if it dies) by the 'stay-awake' task.
Add-Type -Namespace AgentBox -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
$ES_CONTINUOUS = [uint32]'0x80000000'; $ES_SYSTEM_REQUIRED = [uint32]1
while ($true) {
  $onAC = (Get-CimInstance Win32_Battery).BatteryStatus -eq 2
  $flags = if ($onAC) { $ES_CONTINUOUS -bor $ES_SYSTEM_REQUIRED } else { $ES_CONTINUOUS }
  [AgentBox.Power]::SetThreadExecutionState($flags) | Out-Null
  Start-Sleep -Seconds 60
}
'@
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
  -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$box\stay-awake.ps1`""
$principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited
$trigger = @((New-ScheduledTaskTrigger -AtLogOn -User $me), (New-RestartTrigger))
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'stay-awake' -Action $action -Principal $principal -Trigger $trigger -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName 'stay-awake'

# 4. herdr server at logon, in your desktop session, so `claude-remote --session`
#    agents (and `herdr --remote` from the Mac) outlive any one SSH connection.
if (-not (Get-Command herdr -ErrorAction SilentlyContinue)) { Invoke-RestMethod https://herdr.dev/install.ps1 | Invoke-Expression; Update-Path }
$herdr = (Get-Command herdr).Source
# Stable entry point: herdr installs into a per-version folder (changes on `herdr update`), and
# SSH sessions here don't get the user PATH. This shim always runs the newest release.
$herdrCmd = "$box\herdr.cmd"
Set-Content -Path $herdrCmd -Encoding ascii -Value @'
@echo off
setlocal
set "R=%USERPROFILE%\.herdr\packages\standalone\releases"
for /f "delims=" %%d in ('dir /b /ad /o-d "%R%" 2^>nul') do (set "H=%R%\%%d\herdr.exe" & goto run)
echo herdr not found under %R% 1>&2
exit /b 1
:run
"%H%" %*
'@
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
  -Argument "-NoProfile -WindowStyle Hidden -Command & '$herdrCmd' server"
$trigger = @((New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME), (New-RestartTrigger))
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'herdr-server' -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName 'herdr-server'

# 5. Remote Desktop: the fallback when SSH/WSL is stuck (Windows Pro/Enterprise).
#    Group id = the locale-independent name of the "Remote Desktop" firewall group.
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'

# 6. Windows tools for `claude-remote --win`: Git (Claude Code needs Git Bash), gh, Claude Code.
foreach ($id in 'Git.Git', 'GitHub.cli') {
  winget list --id $id -e | Out-Null
  if ($LASTEXITCODE -ne 0) { winget install --id $id -e --silent --accept-package-agreements --accept-source-agreements }
}
if (-not (Test-Path "$env:USERPROFILE\.local\bin\claude.exe")) { Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression }
# 6b. Headless browser testing (Mac: remote-py): per-user Python + a venv with pinned Playwright
#     driving the installed Edge (channel="msedge": no browser download). python.org installer,
#     not winget — winget is a Store alias that doesn't resolve in SSH sessions.
$py = "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe"
if (-not (Test-Path $py)) {
  $inst = "$env:TEMP\python-3.12.8-amd64.exe"
  Invoke-WebRequest https://www.python.org/ftp/python/3.12.8/python-3.12.8-amd64.exe -OutFile $inst -UseBasicParsing
  $p = Start-Process $inst -ArgumentList '/quiet', 'InstallAllUsers=0', 'PrependPath=0', 'Include_launcher=0', 'Include_test=0' -Wait -PassThru
  if ($p.ExitCode -ne 0) { throw "Python installer failed (exit $($p.ExitCode))" }
  Remove-Item $inst
}
$venv = "$env:USERPROFILE\agent-box\pw"
if (-not (Test-Path "$venv\Scripts\python.exe")) { & $py -m venv $venv }
& "$venv\Scripts\python.exe" -m pip install -q --disable-pip-version-check playwright==1.49.1
if ($LASTEXITCODE -ne 0) { throw 'pip install playwright failed' }
Update-Path

# 7. GitHub: one browser login here; WSL borrows this token (wsl-setup.sh).
# via cmd: PS 5.1 turns a redirected native stderr into a terminating error under 'Stop'.
cmd.exe /c 'gh auth status >nul 2>&1'
if ($LASTEXITCODE -ne 0) { gh auth login --hostname github.com --git-protocol https --web }
gh auth setup-git
# Your work repo stays out of this public script: it comes from $env:BOX_REPO (see the top).
$repoDir = if ($env:BOX_REPO_DIR) { $env:BOX_REPO_DIR } elseif ($env:BOX_REPO) { $env:BOX_REPO.Split('/')[-1] } else { '' }
if ($env:BOX_REPO) {
  $work = "$env:USERPROFILE\CascadeProjects\$repoDir"
  if (-not (Test-Path $work)) { gh repo clone $env:BOX_REPO $work }
  # Cloned elevated → owned by Administrators; SSH sessions run unelevated as you and git.exe
  # then refuses the repo ("dubious ownership"). Own it, rather than relaxing safe.directory.
  icacls.exe $work /setowner $me /T /C /Q | Out-Null
} else { Write-Host 'BOX_REPO not set: no work repo cloned.' }

# 7b. WSL networking: the default NAT mode cannot get out over GlobalProtect (curl timed out);
#     mirrored mode shares Windows' interfaces (VPN included) and DNS.
$wslcfg = "$env:USERPROFILE\.wslconfig"
if (-not ((Test-Path $wslcfg) -and (Select-String -Path $wslcfg -Pattern '^networkingMode=mirrored' -Quiet))) {
  Add-Content -Path $wslcfg -Value "[wsl2]`nnetworkingMode=mirrored`ndnsTunneling=true" -Encoding ascii
  wsl.exe --shutdown
}
wsl.exe -d Ubuntu -e bash -c "curl -sS -m 15 -o /dev/null https://github.com"
if ($LASTEXITCODE -ne 0) { throw 'WSL still has no internet (curl github.com failed) — send this to the Mac.' }

# 8. Linux half (interactive: LiteLLM key + the two subscription tokens).
# Download to a file first: with `bash <(curl …)` a failed download ran an empty script and exited 0.
wsl.exe -d Ubuntu -e bash -c "curl -fsSL $raw/wsl-setup.sh -o /tmp/wsl-setup.sh && BOX_REPO='$env:BOX_REPO' BOX_REPO_DIR='$repoDir' bash /tmp/wsl-setup.sh"
if ($LASTEXITCODE -ne 0) { throw "wsl-setup.sh failed (exit $LASTEXITCODE)" }

Write-Host "Done. This box: $env:COMPUTERNAME / user $env:USERNAME / $(& $herdr --version)  (send all three to the Mac)"
Write-Host 'Check sleep is not overridden by policy:'
powercfg /requests
