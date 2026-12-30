#!/usr/bin/env bash
# Build SpartanProbe.ipa for live iOS devices (no Mac required if run in GitHub Actions).
set -euo pipefail
cd -- "$(dirname -- "$0")"

PROJECT="SpartanProbe/SpartanProbe.xcodeproj"
DERIVED="build"
OUT_DIR="$(pwd)/$DERIVED/Build/Products/Release-iphoneos"
APP="$OUT_DIR/SpartanProbe.app"

COMMON=(
    -project "$PROJECT" -target SpartanProbe
    -sdk iphoneos -configuration Release
    "CONFIGURATION_BUILD_DIR=$OUT_DIR"
    IPHONEOS_DEPLOYMENT_TARGET=16.0
    ONLY_ACTIVE_ARCH=NO
)

echo "==> Building SpartanProbe (ad-hoc signature)"
if ! xcodebuild "${COMMON[@]}" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES; then
    echo "==> Ad-hoc signing failed, retrying unsigned (LiveContainer JIT mode can load it)"
    xcodebuild "${COMMON[@]}" \
        CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
fi

test -d "$APP" || { echo "Build output missing: $APP" >&2; exit 1; }
rm -rf Payload SpartanProbe.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr SpartanProbe.ipa Payload
echo "==> Done: $(pwd)/SpartanProbe.ipa"
ls -lh SpartanProbe.ipa
