# ArivaStore

ArivaStore is an iOS app-management project that brings together an app catalog, IPA installation, an app container, device signing workflows, and JIT-related tooling in one SwiftUI interface.

The repository contains the ArivaStore app sources, a Rust-based native core, and supporting iOS components. Some capabilities depend on the iOS version, device pairing, signing entitlements, and the installation target.

## Features

### App catalog and IPA handling
- Add and manage HTTPS app sources using an AltStore-compatible JSON catalog format.
- Browse app metadata, icons, descriptions, and available versions.
- Download apps from a catalog or import an existing `.ipa` file.
- Keep a local list of installed apps and their installation details.

### Flexible installation targets
For an imported or downloaded IPA, choose where it should be installed:
- **Ariva container** — unpack and run a supported app inside ArivaStore's app container.
- **iPhone** — install the app as a regular iOS app using the Apple ID signing flow.
- **LiveContainer** — hand the IPA off to a separately installed LiveContainer instance.

The available target and launch behavior depend on the app and device environment.

### Signing and device management
- Sign in with an Apple ID, including interactive two-factor authentication.
- Work with developer teams, signing certificates, provisioning profiles, and app identifiers.
- Install and refresh signed apps on a paired iOS device.
- Store signing credentials in the iOS Keychain.
- Track signing expiration and schedule a reminder before an installed app's signature expires.
- Check device connectivity and inspect installed apps where pairing support is available.

### App customization
- Change an app's display name and bundle identifier during installation.
- Replace an app icon using an image from the photo library.
- Add dynamic libraries (`.dylib`) to an installation.
- Request an increased memory-limit entitlement when signing, subject to Apple's approval.

Only use dynamic libraries from sources you trust. Injected code runs inside the target app and may access that app's data.

### JIT tools
- Prepare the device for JIT operations and activate JIT for supported apps or processes.
- Use the bundled StikJIT-based extension on supported iOS versions.
- Select built-in or imported JavaScript JIT scripts.
- View operation logs and configure launch behavior for supported installation targets.

The bundled JIT extension declares an iOS 17.4 minimum deployment target. JIT availability also depends on device pairing and the required signing entitlements.

## Requirements

- A compatible iPhone or iPad.
- macOS with Xcode for building the iOS app.
- Rust toolchain and the `aarch64-apple-ios` target for the native core.
- XcodeGen for generating Xcode projects from YAML specifications.
- A suitable Apple ID and signing setup for device installation features.
- Device pairing configuration for features that communicate with a paired device.

The main app target in `project.yml` declares iOS 16.0 as its deployment target. The JIT extension has a separate iOS 17.4 deployment target.

## Building and tests

Run the Rust core tests:

```sh
cargo test --manifest-path core/Cargo.toml
```

The repository also includes a macOS build workflow at `.github/workflows/build.yml` and a build helper at `scripts/build-ipa.sh`. The helper fetches required dependencies and builds an IPA using Xcode and Rust.

**Build configuration note:** the repository currently contains more than one build definition. The root `project.yml` describes the `ArivaStore` target under `app/Sources`, while the checked-in GitHub Actions workflow invokes `scripts/build-ipa.sh`, which archives the `LiveContainer.xcodeproj` project. These paths should be reviewed together before assuming that an Actions artifact contains the app described by the root project specification. Build success and on-device behavior have not been independently verified as part of this README update.

## App source format

ArivaStore reads JSON catalogs with a top-level `name` and an `apps` array. The format is compatible with common AltStore-style sources.

Example:

```json
{
  "name": "Example Source",
  "apps": [
    {
      "name": "Example App",
      "bundleIdentifier": "com.example.app",
      "developerName": "Example Developer",
      "subtitle": "An example application",
      "localizedDescription": "Description of the app.",
      "iconURL": "https://example.com/icon.png",
      "versions": [
        {
          "version": "1.0.0",
          "downloadURL": "https://example.com/example-app.ipa"
        }
      ]
    }
  ]
}
```

Each catalog URL must use HTTPS. The app uses the first entry in `versions` as the latest version when that array is present; otherwise it falls back to the top-level `version` and `downloadURL` fields.

## Repository layout

| Path | Purpose |
| --- | --- |
| `app/Sources/` | ArivaStore SwiftUI app, catalog, installation model, and UI |
| `core/` | Rust native core and device/signing integrations |
| `jit-helper/` | JIT extension request handler |
| `jit/` | StikJIT integration code |
| `arivajit/` | Native JIT support library |
| `project.yml` | XcodeGen project specification |
| `scripts/` | Dependency fetching and build scripts |
| `.github/workflows/` | GitHub Actions build workflow |
| `THIRD_PARTY.md` | Third-party components, sources, and license notes |
| `LICENSE`, `LICENSES/` | Project and bundled component license texts |

## Third-party components and licensing

This repository incorporates code and dependencies from other projects. See [THIRD_PARTY.md](THIRD_PARTY.md) for component attribution, upstream links, and license details.

The repository's top-level license is **AGPL-3.0**. Some included components have their own licenses, including GPL-3.0-or-later, MIT, Apache-2.0, and MPL-2.0. Review the applicable license files before redistributing binaries or modified source code.

## Disclaimer

ArivaStore is an independent community project and is not affiliated with or endorsed by Apple, LiveContainer, or the maintainers of the third-party projects it incorporates. Apple ID authentication, signing, device pairing, and JIT functionality are subject to platform restrictions and may change with iOS updates.
