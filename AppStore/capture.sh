#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/logs
xcodebuild build -project NotiForward.xcodeproj -scheme NotiForwardAppStore -configuration Debug \
  -derivedDataPath build/ScreenshotCapture PRODUCT_BUNDLE_IDENTIFIER=com.ct106.notiforward.capture \
  CODE_SIGN_ENTITLEMENTS= CODE_SIGNING_ALLOWED=NO ENABLE_APP_SANDBOX=NO \
  > build/logs/screenshot-build.log 2>&1
NOTIFORWARD_CAPTURE_OUTPUT="$PWD/AppStore/captures" \
  build/ScreenshotCapture/Build/Products/Debug/NotiForward.app/Contents/MacOS/NotiForward
./AppStore/render.sh
