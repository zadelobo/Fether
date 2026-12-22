#!/usr/bin/env bash
# Installs a pinned XcodeGen, checked against its published digest, and prints the folder to put on PATH.
set -euo pipefail
VERSION=2.49.1 SHA=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
dir=$(mktemp -d)
curl -fsSL --retry 3 -o "$dir/xcodegen.zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
printf '%s  %s\n' "$SHA" "$dir/xcodegen.zip" | shasum -a 256 -c - >&2
unzip -q "$dir/xcodegen.zip" -d "$dir"
echo "$dir/xcodegen/bin"
