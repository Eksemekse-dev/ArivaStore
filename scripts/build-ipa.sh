#!/bin/sh
# Buduje ArivaStore.ipa: rdzeń Rust (logowanie Apple ID i sideload) + aplikacja LiveContainer
# z zakładką Ariva. Wymaga macOS z Xcode 26+ i rustup.
set -eu
cd "$(dirname "$0")/.."
export IPHONEOS_DEPLOYMENT_TARGET=16.0

./scripts/fetch-deps.sh

rustup target add aarch64-apple-ios
cargo build --manifest-path core/Cargo.toml --release --locked --target aarch64-apple-ios

rm -rf build && mkdir -p build
xcodebuild archive \
  -archivePath build/archive \
  -scheme LiveContainer \
  -project LiveContainer.xcodeproj \
  -sdk iphoneos -arch arm64 -configuration Release

rm -rf build/Payload
mv build/archive.xcarchive/Products/Applications build/Payload
# Framework SideStoreSupport jest potrzebny tylko w wariancie z SideStore (jak w LiveContainerze).
rm -rf build/Payload/LiveContainer.app/Frameworks/SideStoreSupport.framework
(cd build && zip -qry ArivaStore.ipa Payload -x "._*" -x ".DS_Store")
echo "Gotowe: build/ArivaStore.ipa"
