#!/bin/sh
set -eu

tests=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
fixture_dir=$(mktemp -d "${TMPDIR:-/tmp}/murmur-ax-fixtures.XXXXXX")
fixture="$fixture_dir/Murmur Synthetic AX Fixture.app"
mkdir -p "$fixture/Contents/MacOS"
cat > "$fixture/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.colosscious.murmur.synthetic-ax-fixture</string>
  <key>CFBundleExecutable</key><string>fixture</string>
  <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST

xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework AppKit -framework ApplicationServices \
    "$tests/appkit-fixture.m" -o "$fixture/Contents/MacOS/fixture"
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -framework AppKit -framework AVFoundation \
    -framework ApplicationServices -framework Carbon -framework CoreGraphics -framework Security \
    "$tests/cross-process-probe.m" "$tests/../pasteboard.m" -o "$fixture_dir/probe"
"$fixture/Contents/MacOS/fixture"
printf 'fixture=%s\nprobe=%s\n' "$fixture" "$fixture_dir/probe"
