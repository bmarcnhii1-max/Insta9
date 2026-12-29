#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
theos=${THEOS:-$HOME/.local/share/meow/tools/theos}
bin=$theos/toolchain/linux/iphone/bin
sdk=$theos/sdks/iPhoneOS9.2.sdk
export PATH="$bin:/usr/bin:/bin"
work=${WARP_WORK:-$HOME/.cache/insta9-armv7-3.5.9}
mkdir -p "$work" build/warp/include
cd "$work"
archive=openssl-3.5.9.tar.gz
if ! test -f "$archive"; then
    curl -fsSL "https://github.com/openssl/openssl/releases/download/openssl-3.5.9/$archive" -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a  $archive" | sha256sum -c -
test -f openssl-3.5.9/Configure || tar xzf "$archive"
mkdir -p cross/SDKs obj
ln -sfn "$sdk" "$work/cross/SDKs/iPhoneOS.sdk"
export CROSS_TOP="$work/cross" CROSS_SDK=iPhoneOS.sdk
cd obj
if ! test -f Makefile; then
    ../openssl-3.5.9/Configure ios-cross CC="$bin/clang" AR="$bin/llvm-ar" RANLIB="$bin/llvm-ranlib" \
      no-shared no-asm no-dso no-tests no-engine no-ui-console no-module no-autoload-config \
      --target=armv7-apple-ios6.0 -miphoneos-version-min=6.0 -isysroot"$sdk" \
      -DBROKEN_CLANG_ATOMICS -Os --prefix=/usr/local
fi
make -j6 build_libs
cp libssl.a libcrypto.a "$root/build/warp/"
cp -R ../openssl-3.5.9/include/openssl "$root/build/warp/include/"
cp -R include/openssl/. "$root/build/warp/include/openssl/"
cp ../openssl-3.5.9/LICENSE.txt "$root/Resources/OpenSSL-LICENSE.txt"
