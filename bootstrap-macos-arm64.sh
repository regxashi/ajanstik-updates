#!/bin/bash
set -euo pipefail

BASE="https://raw.githubusercontent.com/regxashi/ajanstik-updates/main/desktop-updates"
TARGET="/Applications/Ajanstik Operasyon Merkezi.app"
WORKDIR="$(/usr/bin/mktemp -d /tmp/ajanstik-bootstrap.XXXXXX)"
MANIFEST="$WORKDIR/manifest.json"
ZIP="$WORKDIR/Ajanstik-update.zip"
STAGING="$WORKDIR/staging"

cleanup() {
  /bin/rm -rf "$WORKDIR" 2>/dev/null || true
}
trap cleanup EXIT

if [ "$(/usr/bin/uname -m)" != "arm64" ]; then
  echo "Bu bootstrap Apple Silicon (arm64) Mac içindir."
  exit 1
fi

echo "Ajanstik güncelleme bilgisi alınıyor..."
/usr/bin/curl -fL --retry 3 --retry-delay 2 \
  "$BASE/latest-darwin-arm64.json?ts=$(/bin/date +%s)" \
  -o "$MANIFEST"

VERSION="$(/usr/bin/grep -m1 '"version"' "$MANIFEST" | /usr/bin/sed -E 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/')"
EXPECTED_SIZE="$(/usr/bin/grep -m1 '"size"' "$MANIFEST" | /usr/bin/sed -E 's/[^0-9]*([0-9]+).*/\1/')"
EXPECTED_SHA="$(/usr/bin/grep -m1 '"sha256"' "$MANIFEST" | /usr/bin/sed -E 's/.*"sha256"[[:space:]]*:[[:space:]]*"([0-9a-fA-F]+)".*/\1/' | /usr/bin/tr 'A-F' 'a-f')"
PART_COUNT="$(/usr/bin/grep -c '"part"' "$MANIFEST" | /usr/bin/tr -d ' ')"

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || [ -z "$EXPECTED_SIZE" ] || [ ${#EXPECTED_SHA} -ne 64 ] || [ "$PART_COUNT" -lt 1 ]; then
  echo "Güncelleme manifesti doğrulanamadı."
  exit 1
fi

echo "Ajanstik $VERSION indiriliyor ($PART_COUNT parça)..."
: > "$ZIP"
for ((i=0; i<PART_COUNT; i++)); do
  PART="$(/usr/bin/printf '%04d' "$i")"
  echo "Parça $((i+1))/$PART_COUNT"
  /usr/bin/curl -fL --retry 4 --retry-delay 2 \
    "$BASE/$VERSION/darwin-arm64/part-$PART?ts=$(/bin/date +%s)" \
    >> "$ZIP"
done

ACTUAL_SIZE="$(/usr/bin/stat -f%z "$ZIP")"
if [ "$ACTUAL_SIZE" != "$EXPECTED_SIZE" ]; then
  echo "İndirme boyutu doğrulanamadı: $ACTUAL_SIZE / $EXPECTED_SIZE"
  exit 1
fi

ACTUAL_SHA="$(/usr/bin/shasum -a 256 "$ZIP" | /usr/bin/awk '{print $1}' | /usr/bin/tr 'A-F' 'a-f')"
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
  echo "SHA-256 doğrulaması başarısız. Kurulum yapılmadı."
  exit 1
fi

echo "Dosya doğrulandı. Uygulama hazırlanıyor..."
/bin/mkdir -p "$STAGING"
/usr/bin/ditto -x -k "$ZIP" "$STAGING"
SOURCE="$(/usr/bin/find "$STAGING" -maxdepth 1 -type d -name '*.app' -print -quit)"
if [ -z "$SOURCE" ]; then
  echo "Arşivde macOS uygulaması bulunamadı."
  exit 1
fi

/usr/bin/osascript -e 'tell application "Ajanstik Operasyon Merkezi" to quit' >/dev/null 2>&1 || true
for _ in {1..20}; do
  if ! /usr/bin/pgrep -f '/Ajanstik Operasyon Merkezi.app/Contents/MacOS/' >/dev/null 2>&1; then
    break
  fi
  /bin/sleep 0.5
done

install_app() {
  /bin/rm -rf "$TARGET"
  /usr/bin/ditto "$SOURCE" "$TARGET"
  /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
}

if [ -w "/Applications" ]; then
  install_app
else
  /usr/bin/osascript - "$TARGET" "$SOURCE" <<'APPLESCRIPT'
on run argv
  set targetPath to item 1 of argv
  set sourcePath to item 2 of argv
  set commandText to "/bin/rm -rf " & quoted form of targetPath & " && /usr/bin/ditto " & quoted form of sourcePath & " " & quoted form of targetPath & " && /usr/bin/xattr -dr com.apple.quarantine " & quoted form of targetPath & " 2>/dev/null || true"
  do shell script commandText with administrator privileges
end run
APPLESCRIPT
fi

/usr/bin/open "$TARGET"
echo "Ajanstik $VERSION kuruldu ve açıldı."
