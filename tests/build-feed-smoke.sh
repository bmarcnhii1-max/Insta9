#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
tools="$HOME/.local/share/meow/tools/theos"
bin="$tools/toolchain/linux/iphone/bin"
mkdir -p build/smoke
cc=("$bin/clang" -target arm-apple-darwin11 -B "$bin" -arch armv7 -miphoneos-version-min=6.0 -isysroot "$tools/sdks/iPhoneOS9.2.sdk")
for src in tests/feed_smoke.m src/IGModels.m src/IGFeedCache.m src/IGDirectAttachment.m; do
    "${cc[@]}" -c -fobjc-arc -fblocks -Isrc "$src" -o "build/smoke/${src##*/}.o"
done
"${cc[@]}" build/smoke/{feed_smoke,IGModels,IGFeedCache,IGDirectAttachment}.m.o -framework Foundation -lobjc -o build/feed-smoke
"$bin/ldid" -S build/feed-smoke
