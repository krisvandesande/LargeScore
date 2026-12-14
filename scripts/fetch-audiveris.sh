#!/bin/bash
# Fetches Audiveris (AGPL-3.0, unmodified) for bundling into Large Score Converter:
# the Intel build, which the Mac Pro needs and Apple silicon runs through Rosetta.
# Checks the download against the checksum GitHub publishes, agrees to the disk
# image's licence screen (the AGPL itself), and copies the app to
# vendor/audiveris/Audiveris.app (gitignored). scripts/release-converter.sh puts it
# in the app and signs it. Also fetches Tesseract's English data (the same file and
# checksum as scripts/macpro/install.sh) into vendor/tessdata: without it Audiveris
# reads no words (tempo, section names, rehearsal marks).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${AUDIVERIS_VERSION:-5.11.0}"
ASSET="Audiveris-$VERSION-macosx-x86_64.dmg"
work=vendor/audiveris-download
mkdir -p "$work"

ENG_SHA=daa0c97d651c19fba3b25e81317cd697e9908c8208090c94c3905381c23fc047
eng=vendor/tessdata/eng.traineddata
mkdir -p vendor/tessdata
if [ "$(shasum -a 256 "$eng" 2>/dev/null | cut -d' ' -f1)" != "$ENG_SHA" ]; then
  curl -fsSL -o "$eng.part" https://github.com/tesseract-ocr/tessdata/raw/main/eng.traineddata
  if [ "$(shasum -a 256 "$eng.part" | cut -d' ' -f1)" != "$ENG_SHA" ]; then
    rm -f "$eng.part"
    echo "error: checksum mismatch for eng.traineddata" >&2
    exit 1
  fi
  mv "$eng.part" "$eng"
fi
echo "Tesseract English data in vendor/tessdata"
[ -d vendor/audiveris/Audiveris.app ] && [ "$(cat vendor/audiveris/VERSION 2>/dev/null)" = "$VERSION" ] && [ "${1:-}" != "--again" ] && {
  echo "Audiveris $VERSION already in vendor/audiveris"; exit 0; }

read -r url digest < <(gh api "repos/Audiveris/audiveris/releases/tags/$VERSION" \
  --jq ".assets[] | select(.name==\"$ASSET\") | \"\(.browser_download_url) \(.digest)\"")
[ -n "${url:-}" ] || { echo "error: $ASSET not found in release $VERSION" >&2; exit 1; }
dmg="$work/$ASSET"
[ -f "$dmg" ] || curl -sSL -o "$dmg" "$url"
actual="sha256:$(shasum -a 256 "$dmg" | cut -d' ' -f1)"
[ "$actual" = "$digest" ] || { echo "error: checksum mismatch for $ASSET" >&2; rm -f "$dmg"; exit 1; }

mount=$(mktemp -d)
# yes ends on SIGPIPE once hdiutil stops reading: under pipefail that would
# fail the script, so its status is ignored.
{ yes Y || true; } | hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mount" "$dmg" >/dev/null
trap 'hdiutil detach "$mount" -quiet || true' EXIT
rm -rf vendor/audiveris && mkdir -p vendor/audiveris
ditto "$mount/Audiveris.app" vendor/audiveris/Audiveris.app
echo "$VERSION" > vendor/audiveris/VERSION
echo "Audiveris $VERSION in vendor/audiveris"
