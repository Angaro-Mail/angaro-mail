<p align="center">
  <img src="assets/brand/mark.png" width="88" alt="">
</p>

<h1 align="center">Angaro Mail</h1>

<p align="center">
  <b>An open-source email app that warns you before you click.</b><br>
  iPhone · iPad · Mac · Windows · Linux · Android — works with any IMAP/SMTP account.
</p>

<p align="center">
  <a href="https://angaro.io">Website &amp; downloads</a> ·
  <a href="https://angaro.io/check">Check a .eml file in your browser</a> ·
  <a href="SECURITY.md">Security</a>
</p>

<p align="center">
  <img src="docs/desktop-mail-en.webp" width="72%" alt="Angaro Mail on the desktop">
  &nbsp;
  <img src="docs/iphone-inbox-en.webp" width="22%" alt="Angaro Mail on iPhone">
</p>

---

## Why Angaro?

Most phishing doesn't break encryption — it tricks people. Angaro looks at every
mail the way a careful person would and tells you, in plain words, when something
is off.

- **Safety Check** (Angaro Pro) – every message gets a green / yellow / red verdict with the
  reasons: sender lookalikes (`paypa1.com`, `rnicrosoft`), link text that doesn't
  match the target, throwaway senders, failed SPF/DKIM/DMARC, risky attachments.
  Links are compared against **over 1.2 million known phishing domains** from open
  blocklists. Try it for free without installing anything: upload a `.eml` file
  at [angaro.io/check](https://angaro.io/check).
- **No tracking** – remote images and tracking pixels are blocked by default.
  Angaro itself has no open tracking and no analytics SDK.
- **Your mail stays on your device** – the apps talk directly to your mail server
  (IMAP/SMTP, also Gmail and Outlook via OAuth). Reading and sending never goes
  through an Angaro server. Push is optional: an EU relay watches for new mail and
  forwards only sender and subject, end-to-end encrypted, to your devices.
- **End-to-end encrypted sync** – settings, contacts, calendars and signatures
  that sync between your devices are encrypted on the device (AES-256-GCM, key
  derived from your password with PBKDF2). The server only stores ciphertext.
  Mail credentials for push are sealed with **ML-KEM-768** (post-quantum, NIST
  FIPS 203).
- **Everything in one app** – unified inbox, calendar (RFC 5545
  recurrence), contacts with groups, snooze, one-tap unsubscribe; with Pro also
  OpenPGP, rules, templates and scheduled sending.
- **Made in Austria, servers in Germany** (Frankfurt, Nuremberg, Falkenstein).

## Don't trust us — check it

This is the full source code of the apps. Good starting points:

| What | Where |
| --- | --- |
| Safety Check rules and signals | [`packages/angaro_core/lib/src/trust.dart`](packages/angaro_core/lib/src/trust.dart), [`safety.dart`](packages/angaro_core/lib/src/safety.dart) |
| Sync encryption | [`packages/angaro_core/lib/src/cloud/crypto.dart`](packages/angaro_core/lib/src/cloud/crypto.dart) |
| Post-quantum sealing for push | [`packages/angaro_core/lib/src/cloud/push_crypto.dart`](packages/angaro_core/lib/src/cloud/push_crypto.dart) |
| OpenPGP | [`packages/angaro_core/lib/src/pgp.dart`](packages/angaro_core/lib/src/pgp.dart) |
| IMAP/SMTP engine | [`packages/angaro_core/lib/src/mail_service.dart`](packages/angaro_core/lib/src/mail_service.dart), [`sync_engine.dart`](packages/angaro_core/lib/src/sync_engine.dart) |

Found something? Please open an issue — or, for security problems, follow
[SECURITY.md](SECURITY.md).

**What is not in this repository:** the Angaro Cloud (encrypted sync storage,
push relay, optional AI features), the website and the webmailer. The apps work
without an Angaro account; the account adds sync and push. Angaro is free to
use; Angaro Pro (Safety Check, OpenPGP, AI assistant and more) funds the project.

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
[CONTRIBUTING.md](CONTRIBUTING.md) first. If Angaro is useful to you, a ⭐ helps
other people find it.
