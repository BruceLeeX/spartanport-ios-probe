#!/usr/bin/env bash
# Build SpartanProbe.ipa for live iOS devices (no Mac required if run in GitHub Actions).
set -euo pipefail
cd -- "$(dirname -- "$0")"

PROJECT="SpartanProbe/SpartanProbe.xcodeproj"
DERIVED="build"
APP="$DERIVED/Build/Products/Release-iphoneos/SpartanProbe.app"

echo "==> Building SpartanProbe (ad-hoc signature)"
if ! xcodebuild -project "$PROJECT" -target SpartanProbe \
    -sdk iphoneos -configuration Release -derivedDataPath "$DERIVED" \
    IPHONEOS_DEPLOYMENT_TARGET=16.0 \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=YES CODE_SIGNING_ALLOWED=YES \
    ONLY_ACTIVE_ARCH=NO; then
    echo "==> Ad-hoc signing failed, retrying unsigned (LiveContainer JIT mode can load it)"
    xcodebuild -project "$PROJECT" -target SpartanProbe \
        -sdk iphoneos -configuration Release -derivedDataPath "$DERIVED" \
        IPHONEOS_DEPLOYMENT_TARGET=16.0 \
        CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
        ONLY_ACTIVE_ARCH=NO
fi

test -d "$APP" || { echo "Build output missing: $APP" >&2; exit 1; }
rm -rf Payload SpartanProbe.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr SpartanProbe.ipa Payload
echo "==> Done: $(pwd)/SpartanProbe.ipa"
ls -lh SpartanProbe.ipa
