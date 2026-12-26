#!/bin/bash
# Runs Touch/TouchCheck.swift on the app that was built for testing, films it, and puts the film in the log:
# "FILM <base64>" lines, for one small mp4. "TOUCH <time> <what>" says when each thing was done, "FILMING <time>" when the film starts.
set -uo pipefail
phone=$(xcrun simctl list devices available -j | python3 -c "
import json, sys
phones = [d for r, ds in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in ds if 'iPhone' in d['name']]
print(([d for d in phones if d['name'] == 'iPhone 18 Pro'] or phones)[-1]['udid'])")
xcrun simctl bootstatus "$phone" -b >/dev/null
touch() {
  xcodebuild test-without-building -project FortMoxTest.xcodeproj -scheme Touch -configuration Release -destination "id=$phone" -derivedDataPath build/simulator \
    -only-testing "FortMoxTouch/TouchCheck/$1" 2>&1 | grep --line-buffered -E "^TOUCH|error:|Test Case|TEST" | while read -r line; do
      echo "$line"
      # what keeps the app busy while a page comes in
      if [[ $line == *"into a card" ]]; then sample "$(pgrep -x FortMoxTest | tail -1)" 3 1 -mayDie -file build/busy.txt >/dev/null 2>&1 & fi
    done
  return "${PIPESTATUS[0]}"
}
touch testStart || exit 1
xcrun simctl io "$phone" recordVideo --codec h264 --force build/touch.mov 2> >(while read -r line; do echo "FILMING $(python3 -c 'import time; print(time.time())') $line"; done) &
film=$!
sleep 2
touch testBar
result=$?
kill -INT $film
wait $film
avconvert --source build/touch.mov --preset Preset960x540 --output build/film.mp4 --replace >/dev/null
grep -n "" build/busy.txt | head -900 | cut -c1-230 | sed "s/^/BUSY /" || true
ls -l build/touch.mov build/film.mp4
base64 < build/film.mp4 | fold -w 60000 | sed 's/^/FILM /'
exit "$result"
