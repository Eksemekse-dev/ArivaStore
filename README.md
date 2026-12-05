# ArivaStore

Sklep do sideloadingu na iOS: pobiera pliki IPA ze źródeł, podpisuje je Twoim Apple ID
i instaluje bezpośrednio na telefonie. To osobny projekt, nie fork SideStore.

> Stan: wersja 0.1, **jeszcze nie sprawdzona na prawdziwym iPhonie**.

## Co potrafi

- logowanie Apple ID z 2FA (kod na urządzeniu lub SMS),
- źródła w formacie JSON zgodnym ze źródłami AltStore,
- instalacja ze sklepu lub z pliku IPA,
- przed instalacją: zmiana nazwy, bundle ID i ikony oraz wstrzykiwanie plików `.dylib`,
- zwiększony limit pamięci (`increased-memory-limit`) dla instalowanych aplikacji,
- odświeżanie podpisu i przypomnienie dzień przed wygaśnięciem,
- pliki parowania RPPairing (iOS 26.4+) oraz klasyczne (starsze iOS),
- wybór certyfikatu do unieważnienia po osiągnięciu limitu (błąd 7460),
- ręczne ustawienie serwera anisette i nagłówków klienta,
- włączanie JIT przez [StikDebug](https://github.com/StikDebug/StikDebug),
- instalacja i uruchamianie aplikacji w [LiveContainer](https://github.com/LiveContainer/LiveContainer).

## Zmiany logowania u Apple (jesień 2026)

| Objaw | Przyczyna wg zgłoszeń społeczności |
|---|---|
| HTTP 503 | blokada `com.apple.dt.Xcode`, później także etykiety `macOS;` w `X-Mme-Client-Info` |
| -80045 / -80046 | m.in. odrzucanie danych z serwerów anisette opartych o androidowe ADI |

Logowanie obsługuje biblioteka [isideload](https://github.com/nab138/isideload) (MIT),
która używa klienta `akd`, etykiety `Mac OS X` i ponownej inicjalizacji anisette.
Gdy Apple znów coś zmieni: najpierw spróbuj pól w *Ustawienia → Zaawansowane*,
a potem podbij `rev` isideload w `core/Cargo.toml`.

## Budowanie

GitHub Actions (workflow **Build IPA**) tworzy artefakt `ArivaStore-ipa`.
Lokalnie na Macu: `brew install xcodegen && ./scripts/build-ipa.sh`.

## Pierwsza instalacja

1. Zainstaluj niepodpisany `ArivaStore.ipa` z komputera, np. przez
   [iloader](https://iloader.app) lub inne narzędzie podpisujące Twoim Apple ID.
2. Zainstaluj **LocalDevVPN** z App Store i włącz go.
3. Na komputerze utwórz plik parowania narzędziem
   [idevice_pair](https://github.com/jkcoxson/idevice_pair) (od iOS 26.4: *Remote pairing*),
   przenieś go na telefon i zaimportuj w ArivaStore.
4. Włącz *Tryb programisty* (Ustawienia → Prywatność i ochrona).
5. Zaloguj się w ArivaStore i użyj *Sprawdź połączenie*.

Aby ArivaStore odświeżał sam siebie, zainstaluj w nim raz jego własny plik IPA.

## JIT

ArivaStore nie włącza JIT samodzielnie, bo proces nie może podpiąć debuggera do samego siebie.

**StikDebug** (aplikacje na iPhonie i w Ariva): zainstaluj go, zaimportuj w nim plik parowania
i włącz LocalDevVPN. ArivaStore otwiera `stikdebug://enable-jit?bundle-id=…`.
Dla aplikacji w Ariva zamyka się, a StikDebug uruchamia ją na nowo pod debuggerem.
ArivaStore musi być podpisana z uprawnieniem `get-task-allow`.
Skrypt (`universal.js`, `legacy.js` lub własny) liczy się tylko na urządzeniach z TXM (iOS 26+),
a sama aplikacja musi obsługiwać odpowiedni protokół JIT.

**LiveContainer**: wybierz go jako miejsce instalacji. Aplikacje ze źródeł są przekazywane adresem
pobierania, a pliki z telefonu przez „Udostępnij IPA”. W LiveContainer ustaw JIT Enabler na StikDebug.
Uruchamianie zakłada folder `<bundle ID>.app`; kopia zainstalowana drugi raz obok pierwszej
dostaje inną nazwę i trzeba ją uruchomić z samego LiveContainer.

## Format źródła

```json
{
  "name": "Moje źródło",
  "apps": [{
    "name": "Przykład",
    "bundleIdentifier": "com.example.app",
    "developerName": "Ja",
    "localizedDescription": "Opis",
    "iconURL": "https://example.com/icon.png",
    "versions": [{ "version": "1.0", "downloadURL": "https://example.com/app.ipa" }]
  }]
}
```

## Ograniczenia

Darmowe Apple ID: podpis na 7 dni, limit 3 aplikacji i ograniczona liczba App ID.
Odświeżanie jest ręczne. Domyślny serwer anisette jest zewnętrzny (`ani.iloader.app`).

## Licencja

GPL-3.0 (plik `LICENSE`). isideload i idevice: MIT.
