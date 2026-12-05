# Angaro Mail

Angaro Mail is an email app for iPhone, iPad, Mac, Windows, Linux and Android.
It works with any IMAP/SMTP account (Gmail, Outlook, iCloud, your own domain …),
keeps your mail on your device and adds a Safety Check that warns about phishing.

Website: https://angaro.io

This repository contains the **apps** (Flutter) and the shared core library
`packages/angaro_core`. The Angaro Cloud (sync, push, AI features), the website
and the webmailer are not part of this repository.

## Building

Requirements: Flutter (stable) and the platform SDKs you want to build for.

```sh
flutter create --platforms=ios,macos,android,windows,linux .
dart run tool/configure_platforms.dart
flutter pub get
flutter run
```

`tool/configure_platforms.dart` applies Angaro's native code and settings from
`platform_overlay/` to the generated platform folders.

Some features need services that are not included here: push notifications
need your own Firebase/APNs setup, and cloud features need an Angaro account.

## Tests

```sh
flutter test
(cd packages/angaro_core && dart test)
```

## License

Copyright © 2026 Daniel Painter

The source code is licensed under the **GNU Affero General Public License v3.0**
(see [LICENSE](LICENSE)). If you distribute a modified version, or let people
use it over a network, you must make your complete source code available under
the same license.

The name **Angaro**, the logos and the brand images in `assets/brand/` are
**not** covered by this license – see [TRADEMARKS.md](TRADEMARKS.md).
Third-party components are listed in [NOTICE.md](NOTICE.md).

## Contributing

Bug reports and pull requests are welcome – please read
[CONTRIBUTING.md](CONTRIBUTING.md) first. Security issues: see
[SECURITY.md](SECURITY.md).
