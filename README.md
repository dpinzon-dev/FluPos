# FluPos

[English](README.md) | [Español](README.es.md)

**An Android point of sale for Odoo 19, built with Flutter.** FluPos combines product browsing, barcode scanning, payments and a local catalogue for interrupted connections.

## Download

**[Download FluPos 1.0.57 for Android](https://github.com/dpinzon-dev/FluPos/releases/download/v1.0.57/FluPos-1.0.57.apk)**

The [release page](https://github.com/dpinzon-dev/FluPos/releases/tag/v1.0.57) includes the signed APK, corresponding source, license notices and SHA-256 checksums. Odoo 19 Point of Sale and the separate `flu_pos_session_guard` server addon are required.

## Application preview

These are real screenshots of the FluPos Android app, using an English demonstration catalogue. Product illustrations and customer details are demo data.

| Catalogue | Cart | Split payment |
| --- | --- | --- |
| <img src="docs/screenshots/catalogue.png" width="230" alt="English catalogue with product images, stock and categories"> | <img src="docs/screenshots/cart.png" width="230" alt="Cart with quantities, line totals and a clear total due"> | <img src="docs/screenshots/payment.png" width="230" alt="Payment screen with separate cash and bank amounts"> |

| Sale confirmation | Barcode scanner |
| --- | --- |
| <img src="docs/screenshots/confirmation.png" width="230" alt="Saved sale with cash received, change and receipt actions"> | <img src="docs/screenshots/scanner.png" width="230" alt="On-demand scanner with an adjustable reading area and the last scanned product"> |

[Screenshot gallery](docs/screenshots/README.md).

## Features

- Unit-based and weighed products, quantity editing and multiple local carts.
- Name and code search, accent-insensitive matching and spelling suggestions without automatic product selection.
- Nested categories following Odoo's order and colours, with optional category and product images.
- Cash, manually received bank payments and split payments, with amount-due and change calculations.
- Configured price lists, line discounts and cart-only price overrides subject to Odoo permissions.
- On-demand, held-trigger and automatic scanning, with an adjustable reading area, tap-to-focus and sound/vibration feedback.
- Local sale persistence before cart clearing, pending uploads and retries using stable UUIDs.
- Local and Odoo order history, receipt reprints and quantity selection for supported partial cash refunds.
- English and Spanish, theme colours, handedness, scanner settings and currency display options.

## Printing

FluPos prints through the Android print service or a compatible Bluetooth ESC/POS printer. Direct printing uses a saved printer and paper configuration, with no intermediate print dialog. The default paper width is 58 mm. Receipts are printed only when requested.

Android application ID: `com.flupos.flu_pos`.

## Project layout

The Android app and the Odoo addon are **separate repositories**. A sibling-directory layout supports development of both projects:

```text
FluPos/
├── flu_pos/                  # This Flutter repository
└── flu_pos_session_guard/    # Independent Odoo addon repository
```

The app does not contain, build or install the server addon. **FluPos Session Guard** must be installed separately in every Odoo database that receives sales from FluPos. Its own README describes installation and packaging.

## Odoo connection

1. Odoo 19 Point of Sale and FluPos Session Guard must be installed on a deployment that allows Python addons. Odoo Online SaaS is not supported.
2. The connection form accepts the Odoo server URL, a database from the automatically discovered list, and Odoo account credentials.
3. Register selection downloads its catalogue. The register session must be open in Odoo before normal synchronization.

The app obtains an API key using Odoo's supported sign-in flow and stores access credentials in Android secure storage. It attempts renewal when Odoo rejects expired access; changed credentials require sign-in. Network failures preserve credentials for a later retry. HTTPS is required outside a controlled test network.

### Offline sales and register sessions

Each confirmed sale is persisted locally before the cart is replaced. Retrying uses the same UUID and original sale time. Synchronization validates the register, company and session.

If the original session closes before an unsent sale arrives, the app requires reconciliation. Reconciliation allows discarding the upload while retaining the local ticket, or authorizing its upload to the current session using the synchronization time. A sale made knowingly without an open session requires a warning and later authorization; it retains its purchase time only when reconciled on the same local calendar day.

Register closure requires **zero pending uploads on every device**. While offline, the app only knows the last register state it received. Catalogue notifications update changed products and inventory, and the saved cursor recovers missed events after reconnection. A reverse proxy must allow notification requests lasting more than 22 seconds.

### Supported scope

The tested scope includes COP, unit/weighed products, supported price lists and simple percentage taxes. Unsupported lots, serial numbers, combos, tax combinations and incompatible customer fiscal positions are blocked. Invoiced, digital and mixed-payment refunds must be managed in Odoo. Manually recorded bank payments are payments already received externally; FluPos is not a payment-terminal integration or a DIAN electronic-invoicing service.

Bluetooth printing requires a compatible ESC/POS printer. The default paper setting is 58 mm; paper width and dot count must match the printer model. Hardware compatibility must be verified with the intended printer model; the acceptance report records the scope and limits of software and hardware checks.

## Building and running

The recorded development environment uses Flutter **3.44.9**, Dart **3.12.2**, an Android SDK and JDK 17. An emulator or connected Android device is required.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --release
```

Release signing is configured locally in `android/key.properties`:

```properties
storeFile=/secure/path/to/release-key.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=YOUR_KEY_ALIAS
keyPassword=YOUR_KEY_PASSWORD
```

The signing configuration, keystores, credentials and device databases must remain outside Git. Updating an installed APK requires the same package ID and signing key. The standard release build includes ARM32, ARM64 and x86-64.

To package the app and its matching source from a clean, committed checkout:

```sh
python tool/package_release.py
```

Output goes to the ignored `dist/` directory. The app's source and release ZIPs exclude the server addon; the guard is packaged from its own repository.

## Code and contribution

- `lib/domain`: pricing, payments, quantities, search and refund rules.
- `lib/application`: carts, settings, persistence and synchronization coordination.
- `lib/data`: Odoo API access, SQLite storage and migrations.
- `lib/presentation`: catalogue, cart, payment, receipt, order and settings screens.
- `test`: domain, widget and persistence regression tests.

Additional languages require entries in `appLanguages` and translations in `lib/presentation/app_language.dart`. Currency display and quick-key defaults live in `lib/domain/currency_format.dart`; Odoo remains the source of the register currency and accounting precision. Contributions must keep both README languages in sync.

Validation: [test history](TESTING.md), [live acceptance instructions](docs/QA_ACCEPTANCE.md), [Odoo Apps acceptance report](docs/qa/odoo_apps_2026-12-10.md), and [startup measurements](tool/STARTUP_BENCHMARK.md). Historical measurements and acceptance results are specific to their recorded revisions and documented scope.

## Credits

Original author and project creator: **Diego Alexander Pinzon Camargo**.
Copyright and license notices are provided in [NOTICE](NOTICE).

## Contributions and support

Modifications, improvements and community contributions to the original project code are permitted under **AGPL-3.0-only**. Contributions and redistributed derivatives must retain that license and its corresponding-source obligations. Modified versions offered for network interaction must provide the corresponding source as required by section 13. Third-party components retain their own licenses.

The project is provided **without official support, personalized assistance or a maintenance commitment**. Bug reports and improvement proposals may be recorded in the repository; responses, fixes and acceptance of contributions are not guaranteed.

## Project links

| Resource | URL |
| --- | --- |
| App repository | [dpinzon-dev/FluPos](https://github.com/dpinzon-dev/FluPos) |
| Server addon repository | [dpinzon-dev/FluPos-Mobile-App](https://github.com/dpinzon-dev/FluPos-Mobile-App/tree/19.0) |
| APK / releases | [FluPos 1.0.57](https://github.com/dpinzon-dev/FluPos/releases/tag/v1.0.57) |
| Bug reports / contributions | [Issues](https://github.com/dpinzon-dev/FluPos/issues) |

## License

Original FluPos code is licensed under **[GNU AGPL version 3 only](LICENSE)** (`AGPL-3.0-only`); additional notices are provided in [NOTICE](NOTICE). APK distributions must include the corresponding source; modified versions offered for network interaction must comply with section 13. Third-party dependencies retain their own licenses. Session Guard carries its license in its own repository.
