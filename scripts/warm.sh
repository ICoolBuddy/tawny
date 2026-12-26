#!/usr/bin/env bash
# warm.sh phone|watch: runs on a CI Mac that stays on. The simulator is started once and the build folder is kept, so a
# change is built and tested without the minutes a new Mac needs. A request is a commit at refs/warm/<kind>-in, its message
# says what to do: "test testVideo testPost", "look -SomeArgument YES" or "build". The answer is a commit at refs/warm/<kind>-out.
set -u
KIND=$1 IDLE=2700 END=$((SECONDS + 19800)); ROOT=$PWD
case ${KIND%-2} in
  phone) SCHEME=TawnyPhoneUI CASES=TawnyPhoneUITests/PhoneTests APP=Tawny ID=app.tawny.viewer PLATFORM='iOS Simulator' OS=iOS-27 NAME='^iPhone [0-9]+ Pro$' ;;
  watch) SCHEME=TawnyWatchUI CASES=TawnyWatchUITests/WatchTests APP=TawnyWatch ID=app.tawny.viewer.watchkitapp PLATFORM='watchOS Simulator' OS=watchOS-27 NAME='^Apple Watch Series.*46' ;;
  *) echo "phone or watch"; exit 1 ;;
esac
DEV=$(xcrun simctl list devices available -j | jq -r --arg os "$OS" --arg name "$NAME" '[.devices|to_entries[]|select(.key|contains($os))|.value[]|select(.name|test($name))]|last|.udid')
PRODUCTS=$ROOT/build/dd/Build/Products OUT=$ROOT/build/warm

# Where it is, for the one who waits: the message of a commit at refs/warm/<kind>-now.
say() {
  echo "$(date +%T) $1"
  git push -qf origin "$(git -c user.name=warm -c user.email=warm@localhost commit-tree "$(git mktree < /dev/null)" -m "$(date +%T) $1"):refs/warm/$KIND-now" || true
}

# <seconds> <command...>: a hanging simulator must not keep the Mac for hours.
limit() {
  local most=$1 pid rc; shift
  "$@" & pid=$!
  ( sleep "$most"; kill -TERM $pid 2> /dev/null; sleep 20; kill -9 $pid 2> /dev/null ) > /dev/null 2>&1 & local guard=$!
  wait $pid; rc=$?
  pkill -P $guard 2> /dev/null; kill $guard 2> /dev/null
  return $rc
}

build() {
  xcodegen generate --quiet
  xcodebuild build-for-testing -project Tawny.xcodeproj -scheme "$SCHEME" -destination "generic/platform=$PLATFORM" ARCHS=arm64 \
    -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO > "$OUT/build.log" 2>&1
  local rc=$?
  grep -E 'error: |\*\* TEST BUILD' "$OUT/build.log" | sort -u | head -80 >> "$OUT/result.txt"
  [ $rc -eq 0 ] || return $rc
  BUNDLE=$(find "$PRODUCTS" -maxdepth 2 -name "$APP.app" | head -1)
  cp Clips/*.mp4 Clips/*.webm "$BUNDLE"/
}

answer() { # <request>
  local tree commit
  # GitHub takes no file over 100 MB, and one of them would keep the whole answer back.
  find "$OUT" -type f -size +40M -print -delete | sed "s#^$OUT/#left out, too large: #" >> "$OUT/result.txt"
  export GIT_INDEX_FILE=$ROOT/build/out-index; rm -f "$GIT_INDEX_FILE"
  git -C "$OUT" --git-dir="$ROOT/.git" --work-tree="$OUT" add -Af . ; tree=$(git write-tree); unset GIT_INDEX_FILE
  commit=$(git -c user.name=warm -c user.email=warm@localhost commit-tree "$tree" -m "$1")
  git push -qf origin "$commit:refs/warm/$KIND-out" || say "THE ANSWER COULD NOT BE SENT"
}

serve() { # <what> <arguments...>
  local what=$1 began=$SECONDS rc only=() t; shift
  build; rc=$?
  echo "build: $((SECONDS - began)) s, exit $rc" >> "$OUT/result.txt"
  [ $rc -eq 0 ] || return
  say "built in $((SECONDS - began)) s, exit $rc; now: $what $*"
  began=$SECONDS
  # As on a new simulator: nothing saved, no settings of the run before.
  xcrun simctl terminate "$DEV" $ID > /dev/null 2>&1; xcrun simctl uninstall "$DEV" $ID > /dev/null 2>&1
  case $what in
    look)
      xcrun simctl install "$DEV" "$BUNDLE"
      xcrun simctl launch "$DEV" $ID -TawnyDemo YES "$@" >> "$OUT/result.txt" 2>&1
      sleep 5; xcrun simctl io "$DEV" screenshot "$OUT/look.png" 2> /dev/null ;;
    test)
      for t in "$@"; do only+=("-only-testing:$CASES/$t"); done
      rm -rf build/ui.xcresult
      limit $((240 + 300 * ($# > 0 ? $# : 8))) xcodebuild test-without-building -collect-test-diagnostics never -test-timeouts-enabled YES -default-test-execution-time-allowance 300 ${only[@]+"${only[@]}"} -xctestrun "$(ls "$PRODUCTS"/*.xctestrun | head -1)" -destination "id=$DEV" \
        -resultBundlePath build/ui.xcresult -parallel-testing-enabled NO > "$OUT/test.log" 2>&1
      rc=$?
      grep -E "error: |Test Case .*(passed|failed)|\*\* TEST" "$OUT/test.log" | sort -u | head -60 >> "$OUT/result.txt"
      xcrun xcresulttool export attachments --path build/ui.xcresult --output-path build/shots > /dev/null 2>&1
      jq -r '.[]|.testIdentifier as $t|.attachments[]|[.exportedFileName, .suggestedHumanReadableName]|@tsv' build/shots/manifest.json 2> /dev/null |
        while IFS=$'\t' read -r file name; do case $file in *.png|*.mp4|*.txt) mv "build/shots/$file" "$OUT/${name//\//-}" ;; esac; done
      rm -rf build/shots ;;
  esac
  echo "$what: $((SECONDS - began)) s, exit $rc" >> "$OUT/result.txt"
  { sysctl -n vm.loadavg; ps -Aro pcpu,time,comm | sed 's#/.*/##' | head -25; } > "$OUT/busy.txt"
}

mkdir -p "$OUT"
# One after the other: both at once made the first build take 14 minutes instead of two.
if [ -z "${AGAIN:-}" ]; then
say "first build"
build; cat "$OUT/result.txt"; say "first build done, starting the simulator"
xcrun simctl boot "$DEV"; limit 600 xcrun simctl bootstatus "$DEV" -b > /dev/null
say "ready"
fi

# The wallpapers of the lock screen are drawn again and again and take most of the Mac.
xcrun simctl spawn "$DEV" launchctl list 2> /dev/null | awk '/[Pp]oster/ {print $3}' | sort -u | while read -r service; do
  for domain in system user/501 "user/$(id -u)" user/foreground; do xcrun simctl spawn "$DEV" launchctl bootout "$domain/$service" 2> /dev/null && echo "stopped $service in $domain"; done
done
LAST='' HEARD=$SECONDS
while [ $SECONDS -lt $END ] && [ $((SECONDS - HEARD)) -lt $IDLE ]; do
  NOW=$(git ls-remote origin "refs/warm/$KIND-in" | cut -f1)
  if [ -z "$NOW" ] || [ "$NOW" = "$LAST" ]; then sleep 4; continue; fi
  git fetch -q --depth 1 origin "$NOW" && git checkout -qf "$NOW" || { sleep 4; continue; }
  # This script itself has changed: the new one goes on, with the simulator and the build as they are.
  if [ -f scripts/warm.sh ] && ! cmp -s scripts/warm.sh "$0"; then
    cp scripts/warm.sh "$0.new" && mv "$0.new" "$0"; say "continuing with the new warm.sh"
    AGAIN=1 exec bash "$0" "$KIND"
  fi
  LAST=$NOW; HEARD=$SECONDS
  rm -rf "$OUT"; mkdir -p "$OUT"
  read -ra ASK <<< "$(git log -1 --format=%s)"
  echo "$(date +%T) ${ASK[*]} (load $(sysctl -n vm.loadavg | awk '{print int($2)}'))" | tee "$OUT/result.txt"
  serve "${ASK[@]}"
  cat "$OUT/result.txt"
  answer "$NOW"
  say "answered: ${ASK[*]}"
  HEARD=$SECONDS
done
echo "nothing asked for a while, or the time is up"
