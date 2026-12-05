#!/bin/sh
# Buduje niepodpisany ArivaStore.ipa (macOS z Xcode, rustup i xcodegen).
set -eu
cd "$(dirname "$0")/.."
export IPHONEOS_DEPLOYMENT_TARGET=16.0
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
