# Silnik LiveContainer w ArivaStore

Silnik LiveContainer jest wbudowany w całości: to jego projekt Xcode jest bazą repozytorium.

## Czego brakuje
1. Build nie był uruchamiany. Pierwszy przebieg workflow może wymagać poprawek.
2. Wbudowany StikJIT i rozszerzenie `ArivaJIT` zostały usunięte; JIT obsługuje LiveContainer.
3. `litehook` jest pobierany z gałęzi domyślnej; warto przypiąć rewizję w `scripts/fetch-deps.sh`.
4. Wydanie `xcode-27` z LiveContainera zastąpiono `macos-26`; jeśli build zażąda Xcode 27, zmień etykietę.
