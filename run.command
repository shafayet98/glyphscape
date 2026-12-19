#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
swift build -c release
binary_directory="$(swift build -c release --show-bin-path)"
exec "$binary_directory/glyphscape" "$@"
