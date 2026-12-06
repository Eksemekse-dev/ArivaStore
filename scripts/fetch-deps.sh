#!/bin/sh
# Pobiera zależności LiveContainera, które w jego repozytorium są submodułami.
set -eu
cd "$(dirname "$0")/.."
if [ ! -f litehook/src/litehook.h ]; then
  rm -rf litehook
  git clone --depth 1 https://github.com/LiveContainer/litehook litehook
fi

# OpenSSL potrzebny ZSignowi (podpisywanie aplikacji na urządzeniu, jak w LiveContainerze).
if [ ! -d Dependencies/OpenSSL.xcframework ]; then
  mkdir -p Dependencies
  curl -fsSL -o /tmp/OpenSSL.xcframework.zip \
    https://github.com/krzyzanowskim/OpenSSL/releases/download/3.6.5000/OpenSSL.xcframework.zip
  unzip -q /tmp/OpenSSL.xcframework.zip -d Dependencies
  rm -f /tmp/OpenSSL.xcframework.zip
fi
