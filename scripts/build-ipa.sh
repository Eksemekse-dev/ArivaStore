#!/bin/sh
# Buduje niepodpisany ArivaStore.ipa (macOS z Xcode, rustup i xcodegen).
set -eu
cd "$(dirname "$0")/.."
export IPHONEOS_DEPLOYMENT_TARGET=16.0
# Silnik JIT: StikJIT (MPL-2.0) w przypiętej rewizji.
STIKJIT_REV=a9ccad90c7a8cb547f77ff338890e6633a65ac43
if [ "$(git -C vendor/StikJIT rev-parse HEAD 2>/dev/null || true)" != "$STIKJIT_REV" ]; then
  rm -rf vendor/StikJIT
  git init -q vendor/StikJIT
  git -C vendor/StikJIT fetch -q --depth 1 https://github.com/StikDebug/StikJIT "$STIKJIT_REV"
  git -C vendor/StikJIT checkout -q FETCH_HEAD
fi
rustup target add aarch64-apple-ios
cargo build --manifest-path core/Cargo.toml --release --locked --target aarch64-apple-ios
xcodegen generate
xcodebuild -project ArivaStore.xcodeproj -scheme ArivaStore -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO build
rm -rf build/ipa && mkdir -p build/ipa/Payload
cp -R build/Build/Products/Release-iphoneos/ArivaStore.app build/ipa/Payload/
(cd build/ipa && zip -qry ../ArivaStore.ipa Payload)
echo "Gotowe: build/ArivaStore.ipa"
