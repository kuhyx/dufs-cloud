#!/bin/bash
# Builds the public browser version into app/build/site (~/src/utils/site_app).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../app"
flutter pub get
flutter build web --release --csp --no-wasm-dry-run --no-web-resources-cdn --no-source-maps \
    --base-href "${SITE_BASE:-/apps/dufs-cloud/}" --dart-define=SITE_APP=true \
    -o build/site

# The invented files a first visit starts with (lib/site/sample.dart).
rm -rf build/site/sample
cp -r web_sample build/site/sample
python3 ../scripts/make_site_samples.py build/site/sample

# The launcher icon, scaled: the repo keeps no second copy of it.
mkdir -p build/site/icons
icon() { ffmpeg -loglevel error -y -i assets/icon/icon.png -vf "scale=$1:$1" "build/site/$2"; }
icon 32 favicon.png
icon 192 icons/Icon-192.png
icon 512 icons/Icon-512.png

# --no-source-maps still ships flutter.js.map, and the publisher refuses maps.
find build/site -name '*.map' -delete
