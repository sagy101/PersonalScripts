# Forced command for the Mac's monitor key (bin/remote-watch): prints one status line, nothing else.
# Installed as agent-box\watch-status.ps1; authorized_keys pins the monitor key to it with restrict,command=.
$ProgressPreference = 'SilentlyContinue'
"reboot_required=$((New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired)"
