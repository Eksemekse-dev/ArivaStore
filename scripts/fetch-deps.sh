#!/bin/sh
# Pobiera zależności LiveContainera, które w jego repozytorium są submodułami.
set -eu
cd "$(dirname "$0")/.."
if [ ! -f litehook/src/litehook.h ]; then
  rm -rf litehook
  git clone --depth 1 https://github.com/LiveContainer/litehook litehook
fi
