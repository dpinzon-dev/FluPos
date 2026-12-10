# Reproduce the Odoo 19 acceptance checks

`tool/odoo_apps_acceptance.dart` runs the real Dart client against a real server. It creates sales and refunds and can close register sessions. It only accepts `flupos_apps_qa_*` databases whose identity matches `fixture.json`.

Prepare a clean database without demonstration data, Colombia/COP, Point of Sale, two registers, separate cash methods, manual bank payment, retail/wholesale price lists, a customer with a citizenship ID and another with an incompatible fiscal position. Include synthetic unit, 19% VAT, weighed, out-of-catalogue, tracked and other-company products. The cashier `qa.cashier@example.invalid` must have a minimal POS employee role in register A, employee roles enabled and price changes restricted.

Keep private configuration containing `url`, `db`, `login`, `password` and `cashier_password` in a directory ignored by Git. Beside it, save `fixture.json` with the IDs `config_a`, `config_b`, `session_a`, `session_b`, `company`, `rice`, `milk`, `cash`, `bank`, `customer`, `unlisted`, `lot`, `private_product`, `category_root`, `category_child` and `wholesale`.

After `flutter pub get`, run from this repository:

```text
dart run tool/odoo_apps_acceptance.dart <private-config.json> before_guard
# Install Session Guard separately, then continue with the same fixtures.
dart run tool/odoo_apps_acceptance.dart <private-config.json> core
dart run tool/odoo_apps_acceptance.dart <private-config.json> access
dart run tool/odoo_apps_acceptance.dart <private-config.json> sessions
```

`sessions` closes register A, creates another session and tests reconciliation and a concurrent close. Reopen a test session before continuing with the APK. `refund_guards` repeats a case specific to the recorded run: orders 1, 4 and 5 retained in `dart-core-orders.json`, with order 1 invoiced first. These IDs and fixtures must never be taken from a real business database.

The addon is maintained in the sibling `flu_pos_session_guard` repository, not inside this Flutter project. Install/package it using that repository's README. The original December acceptance database was subsequently used for documentation screenshots with English demo products; repeat acceptance checks with a fresh fixture set.

Local verification: `flutter analyze`, `flutter test` and `flutter build apk --release`. Configure signing in the ignored `android/key.properties`, with the keystore also excluded from Git. Independent distributions use their own key; updating an installed app requires its original signing key.

The report in `docs/qa` distinguishes APK, Dart-client and widget checks. Mock cameras and servers do not count as physical camera or printer tests. Historical evidence and raw JSON retain original fixture names and recorded UI strings.
