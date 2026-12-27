#!/bin/bash
# <app> [--self-test | --pages]: starts the built app in a simulator and fails unless its check passes (App/Check/SimulatorCheck.swift).
# Not while something else runs: GitHub's Mac is too small to start a simulator and build at once.
set -euo pipefail
app=$1 check=${2:---self-test}
phone=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
phones = [d for r, ds in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in ds if 'iPhone' in d['name']]
print(([d for d in phones if d['name'] == 'iPhone 18 Pro'] or phones)[-1]['udid'])")
xcrun simctl bootstatus "$phone" -b >/dev/null
xcrun simctl install "$phone" "$app"
# a git server for the cloud backup; the app adds its own key to `keys`
server=$(cd "$(mktemp -d)" && pwd -P)
ssh-keygen -q -t ed25519 -N '' -f "$server/host"
git init -q --bare "$server/cards.git"
touch "$server/keys"
printf '%s\n' "Port 2299" "ListenAddress 127.0.0.1" "HostKey $server/host" "AuthorizedKeysFile $server/keys" "StrictModes no" "UsePAM no" "PidFile none" > "$server/sshd"
/usr/sbin/sshd -D -e -f "$server/sshd" 2> "$server/log" &
sshd=$!
export SIMCTL_CHILD_GIT_KEYS="$server/keys" SIMCTL_CHILD_GIT_SERVER="ssh://$(whoami)@127.0.0.1:2299$server/cards.git"
xcrun simctl launch --console-pty "$phone" dk.renner.fortmox.test "$check" | tee self-test.txt &
launch=$!
( sleep 600; kill $launch 2>/dev/null ) >/dev/null 2>&1 &
guard=$!
wait $launch || true
pkill -P $guard || true
kill $sshd 2>/dev/null || true
echo "In the repository: $(git -C "$server/cards.git" log --all --format=%s | tr '\n' ';')"
grep -q "SELF-TEST END" self-test.txt && ! grep -q "^Failed" self-test.txt || tail -20 "$server/log"
# the screens as text in the log, one line each: "PICTURE <name> <base64 of a JPEG>"
if [ "${GITHUB_REF:-}" != refs/heads/main ]; then
  for picture in "$(xcrun simctl get_app_container "$phone" dk.renner.fortmox.test data)"/Documents/screenshots/*.png; do
    sips -Z 1000 -s format jpeg -s formatOptions 60 "$picture" --out build/picture.jpg >/dev/null
    echo "PICTURE $(basename "$picture" .png) $(base64 < build/picture.jpg | tr -d '\n')"
  done
fi
grep -q "SELF-TEST END" self-test.txt && ! grep -q "^Failed" self-test.txt
