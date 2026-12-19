#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
swift build -c release
binary_directory="$(swift build -c release --show-bin-path)"
binary="$binary_directory/glyphscape"

# Diagnostics and invalid arguments need the invoking terminal.
case "${1:-}" in
    --foreground) shift; exec "$binary" "$@" ;;
    ""|--offline|--procedural|--build-app) ;;
    *) exec "$binary" "$@" ;;
esac
if (( $# > 1 )); then exec "$binary" "$@"; fi

app="$PWD/Glyphscape.app"
if [[ -e "$app" ]]; then
    identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
    if [[ "$identifier" != com.shafayet98.glyphscape || -L "$app" ]]; then
        echo "Refusing to replace an unrelated Glyphscape.app." >&2
        exit 1
    fi
fi

# Prepare and sign the entire bundle before replacing an older local build.
stage="$(mktemp -d "$PWD/.build/package.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Glyphscape.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Packaging/Info.plist "$bundle/Contents/"
cp "$binary" "$bundle/Contents/MacOS/"
cp Sources/GlyphscapeCore/Resources/*.png "$bundle/Contents/Resources/"
/usr/bin/codesign --force --sign - --timestamp=none "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
if ! diff -qr "$bundle" "$app" >/dev/null 2>&1; then
    if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
    if ! mv "$bundle" "$app"; then
        if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$app"; fi
        exit 1
    fi
fi

if [[ "${1:-}" == --build-app ]]; then
    echo "Built $app"
    exit 0
fi
if (( $# )); then
    /usr/bin/open -g "$app" --args "$@"
else
    /usr/bin/open -g "$app"
fi
echo "Glyphscape runs in the menu bar. You can close Terminal. Use Quit in the menu bar to stop it."
