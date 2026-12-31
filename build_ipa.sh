#!/usr/bin/env bash
# Build SpartanProbe.ipa for live iOS devices (no Mac required if run in GitHub Actions).
set -euo pipefail
cd -- "$(dirname -- "$0")"

PROJECT="SpartanProbe/SpartanProbe.xcodeproj"
DERIVED="build"
OUT_DIR="$(pwd)/$DERIVED/Build/Products/Release-iphoneos"
APP="$OUT_DIR/SpartanProbe.app"
LOG_DIR="$(pwd)/$DERIVED/logs"
mkdir -p "$LOG_DIR"

COMMON=(
    -project "$PROJECT" -target SpartanProbe
    -sdk iphoneos -configuration Release
    "CONFIGURATION_BUILD_DIR=$OUT_DIR"
    IPHONEOS_DEPLOYMENT_TARGET=16.0
    ONLY_ACTIVE_ARCH=NO
)

run_xcode() {
    local logfile="$1"; shift
    echo "==> xcodebuild (log: $logfile)"
    if ! xcodebuild "$@" > "$logfile" 2>&1; then
        echo "==> xcodebuild FAILED; emitting error annotations"
        grep -E 'error:|xcodebuild: error:' "$logfile" | head -20 | while IFS= read -r err; do
            echo "::error::$err"
        done
        tail -40 "$logfile"
        return 1
    fi
    tail -5 "$logfile"
    return 0
}

echo "==> Building SpartanProbe (ad-hoc signature)"
if ! run_xcode "$LOG_DIR/adhoc.log" "${COMMON[@]}" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES; then
    echo "==> Ad-hoc signing/build failed, retrying unsigned (LiveContainer JIT mode can load it)"
    run_xcode "$LOG_DIR/unsigned.log" "${COMMON[@]}" \
        CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
fi

test -d "$APP" || { echo "Build output missing: $APP" >&2; exit 1; }
rm -rf Payload SpartanProbe.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr SpartanProbe.ipa Payload
echo "==> Done: $(pwd)/SpartanProbe.ipa"
ls -lh SpartanProbe.ipa
