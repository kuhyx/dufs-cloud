#!/bin/bash
# Builds the public browser version into app/build/site (~/src/utils/site_app).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../app"
flutter pub get
flutter build web --release --csp --no-web-resources-cdn --no-source-maps \
    --base-href "${SITE_BASE:-/apps/dufs-cloud/}" --dart-define=SITE_APP=true \
    -o build/site

# The invented files a first visit starts with (lib/site/sample.dart).
rm -rf build/site/sample
cp -r web_sample build/site/sample

# --no-source-maps still ships flutter.js.map, and the publisher refuses maps.
find build/site -name '*.map' -delete
