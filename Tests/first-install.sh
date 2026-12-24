#!/bin/bash
# Shows what a NEW user gets on this Mac, without touching the permission your own CloseGuard has:
# installs a copy with another name and ID, waits while you give it permission, then removes it.
set -eu
cd "$(dirname "$0")/.."
name="CloseGuard Check"; id=io.github.mauriziojj.closeguard.check; app="/Applications/$name.app"
work=$(mktemp -d); log=~/Library/Logs/CloseGuard.log
[ ! -e "$app" ] || { echo "$app already exists. Remove it first."; exit 1; }
finish() {
    pkill -f "$app/Contents/MacOS/CloseGuard" || true
    rm -rf "$app" "$work"; defaults delete $id 2>/dev/null || true
    for s in Accessibility PostEvent; do tccutil reset $s $id >/dev/null 2>&1 || true; done
    [ ! -d /Applications/CloseGuard.app ] || open /Applications/CloseGuard.app
    echo "Removed $name. Your own CloseGuard is running again."
}
trap finish EXIT
CLOSEGUARD_OUTPUT="$work" Scripts/package-app.sh >/dev/null
mv "$work/CloseGuard.app" "$app"
plutil -replace CFBundleIdentifier -string $id "$app/Contents/Info.plist"
plutil -replace CFBundleName -string "$name" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
pkill -x CloseGuard || true; sleep 1
defaults write $id apps -array com.apple.TextEdit
start=$(($(wc -l < "$log" 2>/dev/null || echo 0) + 1))
open "$app"; open -a TextEdit
cat <<TXT

macOS $(sw_vers -productVersion). Now do what a new user would do:
 1. Follow the orange box in the $name window. Note every step and exact name you see.
 2. When the box disappears, open a new TextEdit window and click its red button. Answer Cancel.
 3. Do the same with TextEdit in full screen, and on a second display if you have one.
Then press Return here.
TXT
read -r
echo "== Copy everything below into the chat =="
sw_vers; tail -n +"$start" "$log"
