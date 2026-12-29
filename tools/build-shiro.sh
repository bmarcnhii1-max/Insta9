#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
theos=${THEOS:-$HOME/.local/share/meow/tools/theos}
bin=$theos/toolchain/linux/iphone/bin
sdk=$theos/sdks/iPhoneOS9.2.sdk
test -s build/warp/libssl.a || bash tools/build-warp-libs.sh
args=(-target armv7-apple-ios6.0 -B "$bin" -isysroot "$sdk" -Os -Ibuild/warp/include)
for dir in vendor/shiro/core/*/; do args+=("-I$dir"); done
objects=()
for file in vendor/shiro/core/*/*.c; do
    obj=build/warp/$(basename "$file" .c).o
    "$bin/clang" "${args[@]}" -c "$file" -o "$obj"
    objects+=("$obj")
done
rm -f build/warp/libshiro.a
"$bin/llvm-ar" rcs build/warp/libshiro.a "${objects[@]}"
"${MEOW:-meow}" build
