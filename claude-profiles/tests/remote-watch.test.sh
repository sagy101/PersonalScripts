#!/usr/bin/env bash
# Runnable check for bin/remote-watch: fake ssh + ifconfig on PATH, assertions on notifications.log.
#   Usage: tests/remote-watch.test.sh   (exit 0 = all pass)
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
mkdir "$t/bin"
cat > "$t/bin/ssh" <<'SH'
#!/bin/bash
a="$(cat "$FAKE_DIR/answer")"
[[ "$a" == unreachable ]] && exit 255
printf '%s\r\n' "$a"
SH
cat > "$t/bin/ifconfig" <<'SH'
#!/bin/bash
printf '\tinet 127.0.0.1 netmask 0xff000000\n\tinet %s netmask 0xffffff00\n' "$(cat "$FAKE_DIR/myip")"
SH
chmod +x "$t/bin/ssh" "$t/bin/ifconfig"
export FAKE_DIR="$t" PATH="$t/bin:$PATH" REMOTE_WATCH_STATE="$t/state" REMOTE_WATCH_DRYRUN=1 REMOTE_WATCH_NET='^198\.51\.100\.'
failed=0
run()    { echo "$1" > "$t/answer"; "$here/bin/remote-watch"; }
count()  { cat "$t/state/notifications.log" 2>/dev/null | grep -c "$1" || true; }
expect() { if [[ "$(count "$1")" -eq "$2" ]]; then echo "ok   $3"; else echo "FAIL $3 ('$1' seen $(count "$1")x, want $2)"; failed=1; fi; }

echo 198.51.100.23 > "$t/myip"
run reboot_required=False;                         expect ': '                    0 "healthy laptop: silent"
run unreachable;                                   expect 'Unreachable'           0 "one miss: silent"
run unreachable;                                   expect 'Unreachable'           1 "two misses: alert"
run unreachable;                                   expect 'Unreachable'           1 "three misses: no repeat"
run reboot_required=False;                         expect 'Back online'           1 "answers again: back online"
run reboot_required=False;                         expect 'Back online'           1 "back online only once"
run reboot_required=True;                          expect 'Restart needed'        1 "restart pending: alert"
run reboot_required=True;                          expect 'Restart'               1 "same day: no repeat"
echo 2000-01-01 > "$t/state/reminded"
run reboot_required=True;                          expect 'Restart still needed'  1 "next day: one reminder"
run reboot_required=False
if [[ ! -e "$t/state/pending_since" ]]; then echo "ok   restarted: pending cleared"; else echo "FAIL restarted: pending_since still set"; failed=1; fi
echo 203.0.113.37 > "$t/myip"
run unreachable; run unreachable; run unreachable; expect 'Unreachable'           1 "Mac off VPN/office: silent"
echo 198.51.100.73 > "$t/myip"
if run 'something odd' 2>/dev/null; then echo "FAIL odd answer: exit 0"; failed=1; else echo "ok   odd answer: exits non-zero"; fi
expect 'Check failed'                                                             1 "odd answer: alert"
exit $failed
