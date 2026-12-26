#!/bin/bash
# start:                          boots a simulator in the background
# <app> [--self-test | --pages]:  starts the built app in it and fails unless its check passes (App/SimulatorCheck.swift)
set -euo pipefail
phone=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
phones = [d for r, ds in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in ds if 'iPhone' in d['name']]
print(([d for d in phones if d['name'] == 'iPhone 18 Pro'] or phones)[-1]['udid'])")
if [ "$1" = start ]; then
  nohup xcrun simctl bootstatus "$phone" -b >/dev/null 2>&1 &
  exit
fi
app=$1 check=${2:---self-test}
xcrun simctl bootstatus "$phone" -b >/dev/null
xcrun simctl install "$phone" "$app"
xcrun simctl launch --console-pty "$phone" dk.renner.fortmox.test "$check" | tee self-test.txt &
launch=$!
( sleep 600; kill $launch 2>/dev/null ) >/dev/null 2>&1 &
guard=$!
wait $launch || true
pkill -P $guard || true
# the screens as text in the log, one line each: "PICTURE <name> <base64 of a JPEG>"
if [ "${GITHUB_REF:-}" != refs/heads/main ]; then
  for picture in "$(xcrun simctl get_app_container "$phone" dk.renner.fortmox.test data)"/Documents/screenshots/*.png; do
    sips -Z 1000 -s format jpeg -s formatOptions 60 "$picture" --out build/picture.jpg >/dev/null
    echo "PICTURE $(basename "$picture" .png) $(base64 < build/picture.jpg | tr -d '\n')"
  done
fi
grep -q "SELF-TEST END" self-test.txt && ! grep -q "^Failed" self-test.txt
