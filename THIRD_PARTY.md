# Cudzy kod w ArivaStore

| Projekt | Do czego | Licencja | Źródło |
|---|---|---|---|
| LiveContainer (całe źródła w tym repozytorium) | silnik uruchamiania aplikacji, interfejs, bootstrap, tweak loader | AGPL-3.0 (`LICENSE`) | https://github.com/LiveContainer/LiveContainer |
| litehook (pobierany przez `scripts/fetch-deps.sh`) | podmiany funkcji w LiveContainerze | zob. repozytorium | https://github.com/LiveContainer/litehook |
| swift-asn1 (Swift Package, pobiera Xcode) | podpisywanie w LiveContainerze | Apache-2.0 | https://github.com/apple/swift-asn1 |
| idevice | połączenie z urządzeniem | MIT | https://github.com/jkcoxson/idevice |
| isideload | logowanie Apple ID i podpisywanie (sideload) | MIT | https://github.com/nab138/isideload |

Kod ArivaStore (`LiveContainerSwiftUI/Ariva/`, `core/`) był na GPL-3.0-or-later
(`LICENSES/GPL-3.0.txt`); w połączeniu z LiveContainerem całość podlega AGPL-3.0.
Pliki LiveContainera zachowują swoje nagłówki i informacje o autorach.

## StikJIT (wbudowany debugger JIT)

- Źródło: https://github.com/StikDebug/StikJIT, rewizja `a9ccad90c7a8cb547f77ff338890e6633a65ac43`
- Licencja: MPL-2.0 (`LICENSES/MPL-2.0.txt`)
- Pobierany i budowany przez `scripts/build-ipa.sh` jako osobny framework. Nasze dodatki:
  `jit/StikJIT+Launch.swift` i `jit/ArivaBridge.swift` (MPL-2.0).
- Zawiera bibliotekę `idevice` (MIT).
