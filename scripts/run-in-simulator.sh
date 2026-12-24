#!/bin/bash
# Starts the built app in a simulator and fails unless its self-test passes.
set -euo pipefail
app=$1
phone=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
phones = [d['udid'] for r, ds in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in ds if 'iPhone' in d['name']]
print(phones[-1])")
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b >/dev/null
xcrun simctl install "$phone" "$app"
xcrun simctl launch --console-pty "$phone" dk.renner.fortmox.test --self-test | tee self-test.txt &
launch=$!
( sleep 900; kill $launch 2>/dev/null ) &
wait $launch || true
mkdir -p build/screenshots
cp "$(xcrun simctl get_app_container "$phone" dk.renner.fortmox.test data)"/Documents/screenshots/*.png build/screenshots/ || true
grep -q "SELF-TEST END" self-test.txt && ! grep -q "^Failed" self-test.txt
