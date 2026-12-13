#!/usr/bin/env bash
# The customer journey's iOS participant on a Mac (attnd-web .github/workflows/journey.yml, job "iOS (simulator)";
# attnd-web docs/system/journey.md → The iOS participant). Builds the app once for the simulator (Debug: the journey
# probe, the static key, the dev server), boots the newest iPhone simulator, then runs scripts/ci/journey.py.
#
#   JOURNEY_RUN=<run> JOURNEY_CI_KEY=… ATTND_API_KEY=… scripts/ci/journey.sh
#
# Env: JOURNEY_RUN, JOURNEY_CI_KEY, ATTND_API_KEY (required); JOURNEY_SERVER (default https://dev.attnd.app; never
# production); JOURNEY_OUT (default build/journey); COMPILATION_CACHE_DIR (optional: Xcode's compilation cache, kept
# between runs by journey.yml as in ios.yml). Everything else: scripts/ci/journey.py.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${JOURNEY_RUN:?JOURNEY_RUN is required}" "${JOURNEY_CI_KEY:?JOURNEY_CI_KEY is required}"
: "${ATTND_API_KEY:?ATTND_API_KEY (the dev server static key) is required}"
export JOURNEY_SERVER="${JOURNEY_SERVER:-https://dev.attnd.app}"
host=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.urlsplit(sys.argv[1]).hostname or "")' "$JOURNEY_SERVER")
case "$host" in attnd.app|www.attnd.app) echo "Refused: the customer journey runs against dev only" >&2; exit 1 ;; esac
export JOURNEY_OUT="${JOURNEY_OUT:-$PWD/build/journey}"
mkdir -p build "$JOURNEY_OUT"

device=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
best = None
for runtime, devs in json.load(sys.stdin)["devices"].items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    for d in devs if m else []:
        ver = (int(m.group(1)), int(m.group(2)))
        if re.match(r"iPhone \d+ Pro$", d["name"]) and (best is None or ver > best[0]):
            best = (ver, d["udid"])
print(best[1] if best else "")')
[ -n "$device" ] || { echo "::error::No iPhone NN Pro simulator on this runner"; exit 1; }
# Boot first: a cold boot takes most of the CPU, and xcodebuild waits for it anyway (scripts/ci/test.sh). Building for
# the generic simulator destination meanwhile was slower (Dec 9, 2026: boot 5:19, the build under it 8:00, vs ~6:20
# boot + build in turn): the warm build needs the CPU the boot takes.
echo "$(date +%T) booting the simulator"
xcrun simctl boot "$device" > /dev/null 2>&1 || true
(xcrun simctl bootstatus "$device" -b > /dev/null 2>&1; echo "$(date +%T) simulator booted") &

# The QR decoder, compiled beside the build (interpreting it with `xcrun swift` takes ~1 min at app.qr_payload).
(xcrun swiftc -O scripts/ci/journey_qr.swift -o build/journey_qr > build/journey_qr.log 2>&1 || true) &
qr_pid=$!
cache=()
if [ -n "${COMPILATION_CACHE_DIR:-}" ]; then
  cache=(COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH="$PWD/$COMPILATION_CACHE_DIR")
fi
# The app (with its App Clip in AppClips/) for the simulator: static key, dev server. Phase 4: signed ad hoc ("Sign to
# Run Locally", no team, no profile) so the simulator build carries the app's entitlements (aps-environment): an
# Apple-silicon simulator can then register a real sandbox APNs token, which dev pushes to (attnd-web
# docs/system/journey.md → Live pushes). JOURNEY_SIGN_SIMULATOR=0, or a failed signed build, builds unsigned as before.
signed=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=YES DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=)
unsigned=(CODE_SIGNING_ALLOWED=NO)
build() {
  xcodebuild build -project Attnd.xcodeproj -scheme Attnd -configuration Debug \
    -destination "id=$device" -derivedDataPath build/JourneyDerivedData \
    ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES "$@" COMPILER_INDEX_STORE_ENABLE=NO ENABLE_DEBUG_DYLIB=NO \
    ATTND_API_KEY="$ATTND_API_KEY" ATTND_SERVER="$host" ${cache[@]+"${cache[@]}"} -quiet 2>&1 | tee -a build/xcodebuild-journey.log
}
: > build/xcodebuild-journey.log
echo "$(date +%T) building"
export JOURNEY_SIGNED=0
if [ "${JOURNEY_SIGN_SIMULATOR:-1}" = "1" ] && build "${signed[@]}"; then
  JOURNEY_SIGNED=1
else
  [ "${JOURNEY_SIGN_SIMULATOR:-1}" = "1" ] && echo "::warning::The signed simulator build failed: unsigned (no APNs token)"
  build "${unsigned[@]}"
fi
echo "$(date +%T) built (signed: $JOURNEY_SIGNED)"
python3 scripts/ci/warnings.py build/xcodebuild-journey.log "Journey build" || true
export JOURNEY_APP="$PWD/build/JourneyDerivedData/Build/Products/Debug-iphonesimulator/Attnd.app"
[ -d "$JOURNEY_APP" ] || { echo "::error::No Attnd.app was built"; exit 1; }
wait "$qr_pid" || true
[ -x build/journey_qr ] && export JOURNEY_QR_BIN="$PWD/build/journey_qr"

xcrun simctl bootstatus "$device" -b > /dev/null
echo "$(date +%T) ready to run"
xcrun simctl ui "$device" appearance light
xcrun simctl status_bar "$device" override --time 9:41 --dataNetwork wifi --wifiMode active --batteryState charged \
  --batteryLevel 100 > /dev/null 2>&1 || true
export JOURNEY_DEVICE="$device"
status=0
python3 scripts/ci/journey.py || status=$?
for b in com.arcu.Attnd com.arcu.Attnd.clip; do xcrun simctl uninstall "$device" "$b" 2>/dev/null || true; done
exit "$status"
