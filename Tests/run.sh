#!/bin/bash
# Runs the click tests against a CloseGuard source folder. For throwaway CI machines only:
# it writes the machine's privacy database, which needs System Integrity Protection off.
# Usage: Tests/run.sh [source folder]   (default: this repository)
set -eu
[ "${CI:-}" = true ] || { echo "CI only: this changes the machine's privacy settings."; exit 2; }
cd "$(dirname "$0")/.."
src=$(cd "${1:-.}" && pwd); work=$(mktemp -d); id=io.github.mauriziojj.closeguard; tid=$id.testtarget
db="/Library/Application Support/com.apple.TCC/TCC.db"; log=~/Library/Logs/CloseGuard.log
mkdir -p shots

CLOSEGUARD_OUTPUT="$work" "$src/Scripts/package-app.sh"
rm -rf /Applications/CloseGuard.app; mv "$work/CloseGuard.app" /Applications/ # tccutil finds only installed apps
t="$work/Target.app/Contents"; mkdir -p "$t/MacOS"
swiftc -swift-version 5 Tests/target.swift -o "$t/MacOS/Target"
plutil -create xml1 "$t/Info.plist"
plutil -insert CFBundleIdentifier -string $tid "$t/Info.plist"; plutil -insert CFBundleExecutable -string Target "$t/Info.plist"
plutil -insert CFBundleName -string Target "$t/Info.plist"; plutil -insert CFBundlePackageType -string APPL "$t/Info.plist"
codesign --force --sign - "$work/Target.app"
swiftc -swift-version 5 Tests/driver.swift -o "$work/driver"
clang -fobjc-arc -framework Cocoa Tests/vdisplay.m -o "$work/vdisplay"

sql() { for i in 1 2 3 4 5; do sudo sqlite3 -cmd ".timeout 10000" "$db" "$1" && return; sleep $i; done; return 1; }
grant() { # client, type (0 bundle ID, 1 path), value (2 allowed, 0 denied)
    for s in Accessibility PostEvent; do
        sql "INSERT OR REPLACE INTO access(service,client,client_type,auth_value,auth_reason,auth_version,csreq,policy_id,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags,last_modified) VALUES('kTCCService$s','$1',$2,$3,4,1,NULL,NULL,0,'UNUSED',NULL,0,$(date +%s));"
    done; }
reload() { sudo launchctl stop com.apple.tccd || true; sleep 2; }
start() { pkill -x CloseGuard || true; sleep 1; : > "$log"; open /Applications/CloseGuard.app; sleep 6; cat "$log"; }

sw_vers; csrutil status || true
# On some GitHub machines the system's icon service never answers, which freezes every app that shows an alert.
icons() { perl -e 'alarm 20; exec @ARGV' osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.iconForFile("/Applications").size.width' >/dev/null 2>&1; }
if icons; then echo "icon service: ok"; else
    echo "icon service: no answer (without CloseGuard), restarting it"
    sudo killall -9 iconservicesagent iconservicesd || true; sleep 3; icons && echo "icon service: ok now" || echo "icon service: still no answer"
fi
defaults write $id apps -array $tid
grant "$work/driver" 1 2; grant $id 0 0; reload

echo "== Without permission"
start
grep -Eq 'working=false|trusted=false' "$log" && echo "PASS  no permission is noticed" || { echo "FAIL  no permission is noticed"; bad=1; }

# Waits until CloseGuard says it works again, and says how long that took.
works() {
    for s in $(seq 20); do
        grep 'working=' "$log" | tail -1 | grep -q 'working=true' && { echo "PASS  $1 (after $s s)"; return; }
        "$work/driver" announce; sleep 1
    done
    echo "FAIL  $1: not within 20 s, restarting it"; bad=1; start; }

echo "== Permission given while it runs, like a new user does"
grant $id 0 2; reload; works "starts by itself after permission"
"$work/driver" "$work/Target.app" "$(pgrep -x CloseGuard)" "$work/vdisplay" || { bad=1; sample CloseGuard 1 2>/dev/null | grep -A95 'Call graph' | sed 's/^[ +|!:]*//' | cut -c1-150 || true
    sudo sample iconservicesagent 1 2>/dev/null | grep -A60 'Call graph' | sed 's/^[ +|!:]*//' | cut -c1-150 || true; }

echo "== Permission taken away while running"
tccutil reset Accessibility $id || bad=1 # like removing it in System Settings
tccutil reset PostEvent $id || true
sleep 6
grep 'working=' "$log" | tail -1 | grep -q 'working=false' && echo "PASS  lost permission is noticed" || { echo "FAIL  lost permission is noticed"; bad=1; }
tail -4 "$log"
"$work/driver" "$work/Target.app" "$(pgrep -x CloseGuard)" "$work/vdisplay" "other clicks pass" || bad=1
echo "== Permission given back"
grant $id 0 2; reload; works "starts again by itself"
"$work/driver" "$work/Target.app" "$(pgrep -x CloseGuard)" "$work/vdisplay" "close after asking" || bad=1
cat "$log"; pkill -x CloseGuard || true
exit ${bad:-0}
