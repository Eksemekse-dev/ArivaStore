# Cudzy kod w ArivaStore

ArivaStore jest na licencji GPL-3.0-or-later (plik `LICENSE`).

| Projekt | Do czego | Licencja | Źródło |
|---|---|---|---|
| StikJIT (StikDebug), ze skryptami `universal.js` i `legacy.js` | wbudowany silnik JIT | MPL-2.0 (`LICENSES/MPL-2.0.txt`) | https://github.com/StikDebug/StikJIT, rewizja `a9ccad90c7a8cb547f77ff338890e6633a65ac43` |
| idevice (także `libidevice_ffi.a` dołączona do StikJIT) | połączenie z urządzeniem | MIT | https://github.com/jkcoxson/idevice |
| isideload | logowanie Apple ID i podpisywanie | MIT | https://github.com/nab138/isideload |

Plik `jit/StikJIT+Launch.swift` to dodatek ArivaStore do StikJIT, udostępniony na MPL-2.0.
Pliki StikJIT nie są modyfikowane; pobiera je `scripts/build-ipa.sh`.

## LiveContainer

https://github.com/LiveContainer/LiveContainer (AGPL-3.0). Na razie ArivaStore tylko otwiera
osobno zainstalowaną aplikację i nie zawiera jej kodu. Po wbudowaniu kodu LiveContainer całość
będzie musiała spełniać także warunki AGPL-3.0, a tekst licencji i informacje o autorach
zostaną dodane razem z tym kodem.
