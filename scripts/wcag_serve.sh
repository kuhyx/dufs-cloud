#!/bin/bash
# Serves the built web gallery over invented files, for the WCAG gate
# ([wcag] in repo-contract.toml). Nothing of the real cloud is read.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
root="$repo/web/.wcag-root"

rm -rf "$root"
mkdir -p "$root/Photos"
cp app/web_sample/* "$root/"
python3 "$repo/scripts/make_site_samples.py" "$root/Photos"
cp -r "$repo/web/dist/." "$root/"

exec dufs "$root" --bind 127.0.0.1 --port "${WCAG_PORT:-8931}" --render-spa --allow-all
