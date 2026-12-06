# ArivaStore

Jedna aplikacja na iOS: **silnik LiveContainer** (uruchamianie aplikacji w kontenerze) oraz
**sklep ArivaStore** (źródła w formacie AltStore, logowanie Apple ID, sideload na iPhone'a).

> Stan: **jeszcze nie zbudowane ani nie sprawdzone na prawdziwym iPhonie.**
> Pierwszy build w GitHub Actions może wymagać poprawek.

## Jak to jest złożone

- Bazą jest cały projekt [LiveContainer](https://github.com/LiveContainer/LiveContainer)
  (AGPL-3.0): aplikacja, bootstrap, tweak loader, rozszerzenia i jego SwiftUI z zakładkami.
- Zakładka **Ariva** (`LiveContainerSwiftUI/Ariva/`) to kod ArivaStore: sklep, logowanie Apple ID,
  sideload na ekran główny, odświeżanie podpisu.
- Rdzeń `core/` (Rust, na bazie isideload i idevice) jest dołączany jako biblioteka statyczna.
- Przycisk „W LiveContainer” w sklepie przekazuje pobrany plik IPA silnikowi LiveContainer
  (to samo, co „Zainstaluj z pliku” w zakładce Aplikacje).
- Usunięte względem starego ArivaStore: kontener Ariva (`GuestRunner`), wbudowany StikJIT
  (rozszerzenie `ArivaJIT`) oraz uruchamianie zewnętrznego LiveContainera. JIT ustawia się
  w ustawieniach LiveContainera (JIT Enabler, np. StikDebug).

## Budowanie

GitHub Actions: workflow **Build IPA** tworzy artefakt `ArivaStore-ipa`.
Lokalnie na Macu: `./scripts/build-ipa.sh` (Xcode 26+, rustup).
Skrypt sam pobiera `litehook` (w LiveContainerze to submoduł).

## Pierwsza instalacja

Zainstaluj niepodpisany `ArivaStore.ipa` z komputera (np. iloader lub inne narzędzie podpisujące
Twoim Apple ID). Na iPhonie włącz Tryb programisty. Dalsza konfiguracja jak w LiveContainerze
oraz, dla sideloadu na ekran główny, zakładka Ariva → Ustawienia: Apple ID, plik parowania
(RPPairing, iOS 26.4+), LocalDevVPN.

## Format źródła

```json
{
  "name": "Moje źródło",
  "apps": [{
    "name": "Przykład",
    "bundleIdentifier": "com.example.app",
    "developerName": "Ja",
    "iconURL": "https://example.com/icon.png",
    "versions": [{ "version": "1.0", "downloadURL": "https://example.com/app.ipa" }]
  }]
}
```

## Licencja

Całość: **AGPL-3.0** (plik `LICENSE`, tekst LiveContainera). Kod ArivaStore był na GPL-3.0
(`LICENSES/GPL-3.0.txt`), która jest zgodna z AGPL-3.0. Szczegóły: [THIRD_PARTY.md](THIRD_PARTY.md).
Udostępniając zbudowaną aplikację, udostępnij także jej źródła (AGPL-3.0 §13 i §6).
