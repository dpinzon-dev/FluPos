# FluPos

[English](README.md) | [Español](README.es.md)

**An Android point of sale for Odoo 19, built with Flutter.** FluPos combines product browsing, barcode scanning, payments and a local catalogue for interrupted connections.

## See it in action

These are real screenshots of the FluPos Android app, using an English demonstration catalogue. Product illustrations and customer details are demo data.

| Catalogue | Cart | Split payment |
| --- | --- | --- |
| <img src="docs/screenshots/catalogue.png" width="230" alt="English catalogue with product images, stock and categories"> | <img src="docs/screenshots/cart.png" width="230" alt="Cart with quantities, line totals and a clear total due"> | <img src="docs/screenshots/payment.png" width="230" alt="Payment screen with separate cash and bank amounts"> |

| Sale confirmation | Barcode scanner |
| --- | --- |
| <img src="docs/screenshots/confirmation.png" width="230" alt="Saved sale with cash received, change and receipt actions"> | <img src="docs/screenshots/scanner.png" width="230" alt="On-demand scanner with an adjustable reading area and the last scanned product"> |

[View the screenshots](docs/screenshots/README.md).

## Features

- Sell unit-based and weighed products, edit quantities and manage multiple local carts.
- Search names and codes, ignore accents, and review spelling suggestions without automatically adding a product.
- Navigate nested categories using Odoo's order and colours; show category and product images when enabled.
- Record cash, manually received bank payments and split payments; calculate the amount due and change.
- Use configured price lists, line discounts and cart-only price overrides according to Odoo permissions.
- Scan on demand, while holding the trigger, or automatically. Adjust the reading area, tap to focus, and receive sound and vibration feedback.
- Save sales before clearing the cart, retain pending uploads locally and retry using stable UUIDs.
- View local and Odoo orders, reprint receipts, and select quantities for supported partial cash refunds.
- Choose English or Spanish, a theme colour, handedness, scanner settings and currency display options.

## Printing

FluPos prints through the Android print service or a compatible Bluetooth ESC/POS printer. Direct printing uses a saved printer and paper configuration, with no intermediate print dialog. The default paper width is 58 mm. Receipts are printed only when requested.

Android application ID: `com.flupos.flu_pos`.

## Project layout

The Android app and the Odoo addon are **separate repositories**. Keep them next to each other when working on both:

```text
FluPos/
├── flu_pos/                  # This Flutter repository
└── flu_pos_session_guard/    # Independent Odoo addon repository
```

The app does not contain, build or install the server addon. Install **FluPos Session Guard** separately in every Odoo database that receives sales from FluPos. Its own README describes installation and packaging.

## Connect to Odoo

1. Install Odoo 19 Point of Sale and FluPos Session Guard on a deployment that allows Python addons. This integration is not for Odoo Online SaaS.
2. Enter the Odoo server URL. Choose a database from the automatically discovered list, then sign in with an Odoo username and password.
3. Select a register and download its catalogue. Open the register session in Odoo before normal synchronization.

The app obtains an API key using Odoo's supported sign-in flow and stores access credentials in Android secure storage. It attempts renewal when Odoo rejects expired access; changed credentials require sign-in. Network failures preserve credentials for a later retry. HTTPS is required outside a controlled test network.

### Offline sales and register sessions

Each confirmed sale is persisted locally before the cart is replaced. Retrying uses the same UUID and original sale time. Synchronization validates the register, company and session.

If the original session closes before an unsent sale arrives, the app requires reconciliation. Reconciliation allows discarding the upload while retaining the local ticket, or authorizing its upload to the current session using the synchronization time. A sale made knowingly without an open session requires a warning and later authorization; it retains its purchase time only when reconciled on the same local calendar day.

Check that every device has **zero pending uploads before closing a register**. While offline, the app only knows the last register state it received. Catalogue notifications update changed products and inventory, and the saved cursor recovers missed events after reconnection. A reverse proxy must allow notification requests lasting more than 22 seconds.

### Supported scope

The tested scope includes COP, unit/weighed products, supported price lists and simple percentage taxes. Unsupported lots, serial numbers, combos, tax combinations and incompatible customer fiscal positions are blocked. Invoiced, digital and mixed-payment refunds must be managed in Odoo. Manually recorded bank payments are payments already received externally; FluPos is not a payment-terminal integration or a DIAN electronic-invoicing service.

Bluetooth printing requires a compatible ESC/POS printer. The default paper setting is 58 mm; paper width and dot count must match the printer model. Hardware compatibility must be verified with the intended printer model; the acceptance report records the scope and limits of software and hardware checks.

## Build and run

The recorded development environment uses Flutter **3.44.9**, Dart **3.12.2**, an Android SDK and JDK 17. Install an emulator or connect an Android device.

```sh
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --release
```

Configure release signing locally in `android/key.properties`:

```properties
storeFile=/secure/path/to/release-key.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=YOUR_KEY_ALIAS
keyPassword=YOUR_KEY_PASSWORD
```

Never commit this file, a keystore, credentials or device databases. Updating an installed APK requires the same package ID and signing key. The standard release build includes ARM32, ARM64 and x86-64.

To package the app and its matching source from a clean, committed checkout:

```sh
python tool/package_release.py
```

Output goes to the ignored `dist/` directory. The app's source and release ZIPs exclude the server addon; package the guard from its own repository.

## Code and contribution

- `lib/domain`: pricing, payments, quantities, search and refund rules.
- `lib/application`: carts, settings, persistence and synchronization coordination.
- `lib/data`: Odoo API access, SQLite storage and migrations.
- `lib/presentation`: catalogue, cart, payment, receipt, order and settings screens.
- `test`: domain, widget and persistence regression tests.

To add a language, extend `appLanguages` and translations in `lib/presentation/app_language.dart`. Currency display and quick-key defaults live in `lib/domain/currency_format.dart`; Odoo remains the source of the register currency and accounting precision. Keep both README languages in sync when contributing.

Validation: [test history](TESTING.md), [live acceptance instructions](docs/QA_ACCEPTANCE.md), [Odoo Apps acceptance report](docs/qa/odoo_apps_2026-12-10.md), and [startup measurements](tool/STARTUP_BENCHMARK.md). Historical measurements and acceptance results are specific to their recorded revisions and documented scope.

## Project links

| Resource | URL |
| --- | --- |
| App repository | **To be added** <!-- APP_REPOSITORY_URL --> |
| Session Guard repository | **To be added** <!-- GUARD_REPOSITORY_URL --> |
| APK / releases | **To be added** <!-- RELEASES_URL --> |
| Issues / support | **To be added** <!-- SUPPORT_URL --> |

## License

Original FluPos code is licensed under **[GNU AGPL version 3 only](LICENSE)** (`AGPL-3.0-only`); see [NOTICE](NOTICE). APK distributions must include the corresponding source; modified versions offered for network interaction must comply with section 13. Third-party dependencies retain their own licenses. Session Guard carries its license in its own repository.
