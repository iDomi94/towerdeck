# TowerDeck – native iOS (SwiftUI)

A native SwiftUI port of the Flutter app in this repository. Same features,
same Unraid GraphQL API, same translations – but built with Apple's own
frameworks, so it gets the system look (Liquid Glass tab bar, menus, sheets)
and has **no third-party dependencies**.

| Flutter | Native |
|---|---|
| `lib/core/api/unraid_client.dart` | `TowerDeck/Core/UnraidClient.swift` – `URLSession`, TLS pinning via `URLSessionDelegate` |
| `lib/core/api/unraid_api.dart` | `TowerDeck/Core/UnraidAPI.swift` – same GraphQL documents |
| `lib/core/api/demo_api.dart` | `TowerDeck/Core/DemoAPI.swift` |
| `lib/core/models/models.dart`, `format.dart` | `TowerDeck/Core/Models.swift`, `Format.swift` |
| `lib/data/` (Riverpod, secure storage) | `TowerDeck/Data/` – `@Observable` model, Keychain |
| `lib/features/*` | `TowerDeck/Views/*` |
| `lib/l10n/*.arb` | generated: `Resources/*.lproj`, `Core/Strings.swift` |
| `test/*` | `TowerDeckTests/*` (Swift Testing) |

Requires iOS 18 or newer.

## Build and run

```sh
cd native-ios
open TowerDeck.xcodeproj          # pick a simulator or your iPhone, then Run
```

Command line:

```sh
xcodebuild test -project TowerDeck.xcodeproj -scheme TowerDeck \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

To run on a real device, set your team under *Signing & Capabilities*.
The bundle ID is `io.github.halvar20000.towerdeck.native`, so the native and the
Flutter build can be installed side by side; use the Flutter ID to replace it.

## Project file

`TowerDeck.xcodeproj` is generated from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen) and committed, so XcodeGen is
only needed when you add or remove files:

```sh
brew install xcodegen
xcodegen generate
```

## Translations

`lib/l10n/app_<lang>.arb` stays the single source of truth for both apps.
After changing an ARB file, regenerate the native strings:

```sh
python3 tools/gen_l10n.py
```

This writes `TowerDeck/Resources/<lang>.lproj/Localizable.strings` and the typed
accessors in `TowerDeck/Core/Strings.swift` (like Flutter's `AppLocalizations`).

## Differences from the Flutter app

- Native iOS controls: menus instead of popup menus, swipe actions instead of
  `Dismissible`, alerts and sheets, segmented pickers.
- The WebGUI sign-in web view also accepts self-signed certificates when
  "Accept self-signed certificate" is on (the Flutter web view cannot).
- The "Licenses" page is gone: there are no third-party packages to list.
