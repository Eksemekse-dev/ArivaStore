#!/bin/sh
# Buduje ArivaStore.ipa: rdzeń Rust (logowanie Apple ID i sideload) + aplikacja LiveContainer
# z zakładką Ariva. Wymaga macOS z Xcode, rustup i xcodegen.
set -eu
cd "$(dirname "$0")/.."
export IPHONEOS_DEPLOYMENT_TARGET=16.0

./scripts/fetch-deps.sh

rustup target add aarch64-apple-ios
cargo build --manifest-path core/Cargo.toml --release --target aarch64-apple-ios

# Wbudowany debugger JIT: StikJIT (MPL-2.0) w przypiętej rewizji.
STIKJIT_REV=a9ccad90c7a8cb547f77ff338890e6633a65ac43
if [ "$(git -C vendor/StikJIT rev-parse HEAD 2>/dev/null || true)" != "$STIKJIT_REV" ]; then
  rm -rf vendor/StikJIT
  git init -q vendor/StikJIT
  git -C vendor/StikJIT fetch -q --depth 1 https://github.com/StikDebug/StikJIT "$STIKJIT_REV"
  git -C vendor/StikJIT checkout -q FETCH_HEAD
fi

rm -rf build && mkdir -p build
xcodegen generate --spec jit/project.yml
xcodebuild -project jit/StikJIT.xcodeproj -scheme StikJIT -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/jit \
  CODE_SIGNING_ALLOWED=NO build
xcodebuild archive \
  -archivePath build/archive \
  -scheme LiveContainer \
  -project LiveContainer.xcodeproj \
  -sdk iphoneos -arch arm64 -configuration Release

rm -rf build/Payload
mv build/archive.xcarchive/Products/Applications build/Payload
# Framework SideStoreSupport jest potrzebny tylko w wariancie z SideStore (jak w LiveContainerze).
rm -rf build/Payload/LiveContainer.app/Frameworks/SideStoreSupport.framework
# Aplikacja ładuje StikJIT dopiero w czasie działania (dlopen), więc wystarczy go dołożyć.
cp -R build/jit/Build/Products/Release-iphoneos/StikJIT.framework build/Payload/LiveContainer.app/Frameworks/
test -f build/Payload/LiveContainer.app/Frameworks/StikJIT.framework/universal.js
nm -gU build/Payload/LiveContainer.app/Frameworks/StikJIT.framework/StikJIT | grep -q ariva_jit_run
# ArivaJIT leży w paczce jako zwykły plik: ArivaStore wstrzykuje go do instalowanych aplikacji, nie do siebie.
xcrun -sdk iphoneos clang -dynamiclib -arch arm64 -miphoneos-version-min=14.0 -fobjc-arc -Os \
  -framework Foundation -framework UIKit -install_name @rpath/ArivaJIT.dylib \
  -o build/Payload/LiveContainer.app/ArivaJIT.dylib arivajit/ArivaJIT.m
# Dołącz plik tunelu WireGuard, jeśli jest w repozytorium.
if [ -f Resources/ArivaStore.conf ]; then
  cp Resources/ArivaStore.conf build/Payload/LiveContainer.app/ArivaStore.conf
fi

(cd build && zip -qry ArivaStore.ipa Payload -x "._*" -x ".DS_Store")
echo "Gotowe: build/ArivaStore.ipa"
