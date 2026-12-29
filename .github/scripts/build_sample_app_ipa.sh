#!/bin/bash
# Builds the sample app (scheme ConsentViewController_Example, product SPGDPRExampleApp) for real devices without code
# signing and packages it as an .ipa.
#
# The .ipa is NOT signed: it can't be installed on a device as it is. It is meant for services that re-sign the app
# themselves (e.g. BrowserStack) or for a signing step that runs afterwards.
#
# Usage: [DIDOMI_VERSION=x.y.z] .github/scripts/build_sample_app_ipa.sh [output directory, default build/ipa]
#   PROJECT_ROOT: the project to build, defaults to the repository this script is in.
#   DIDOMI_VERSION: builds against this Didomi-XCFramework version instead of the one pinned in the podspec (the
#   podspec is edited in the working copy only). Ignored when the podspec has no Didomi dependency (e.g. develop). Needed while the branch uses Didomi APIs newer than the pinned version.
set -eo pipefail

ROOT="${PROJECT_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
OUTPUT="${1:-$ROOT/build/ipa}"
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac
ARCHIVE="$ROOT/build/SPGDPRExampleApp.xcarchive"
APP_NAME="SPGDPRExampleApp"

rm -rf "$ARCHIVE" "$OUTPUT"
mkdir -p "$OUTPUT/Payload"

cd "$ROOT/Example"
# The checked in Pods.xcodeproj lags behind the sources (files added or removed since the last `pod install`).
if [ -n "$DIDOMI_VERSION" ] && grep -q "Didomi-XCFramework" ../ConsentViewController.podspec; then
  sed -i.bak -E "s/('Didomi-XCFramework', *')[^']+'/\\1$DIDOMI_VERSION'/" ../ConsentViewController.podspec
  rm ../ConsentViewController.podspec.bak
  pod update Didomi-XCFramework
else
  pod install
fi
xcodebuild archive \
  -workspace ConsentViewController.xcworkspace \
  -scheme ConsentViewController_Example \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  | { if command -v xcpretty >/dev/null; then xcpretty; else cat; fi; }

APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
[ -d "$APP" ] || { echo "error: $APP not found in the archive"; exit 1; }

cp -R "$APP" "$OUTPUT/Payload/"
(cd "$OUTPUT" && zip -qry "$APP_NAME.ipa" Payload && rm -rf Payload)
echo "Built $OUTPUT/$APP_NAME.ipa"
