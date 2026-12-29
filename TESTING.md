# Test history

This document translates the historical test notes. Counts, timings, fixture names and limitations refer to the revisions recorded below. For the later clean-database run, see the [December Odoo Apps acceptance report](docs/qa/odoo_apps_2026-12-10.md).

## Native image placeholders (1.0.59)

185 automated tests and static analysis passed. Regression coverage includes readable server colours, repeatable fallback colours, using a card before its photograph loads, replacement by a decoded photograph, missing/offline images, optional Odoo-field discovery and permission handling. Existing category-icon priority tests also passed.

The [release AOT image benchmark](tool/CATALOG_IMAGE_BENCHMARK.md) records 12 samples per variant and an additional runner cross-check. Named colour placeholders are available in the first catalogue frame. Photograph loading remained approximately 82 ms in the primary fixture, so this is a presentation improvement rather than a measured photograph-loading or application-startup speedup.

## Receipt information and scanner feedback

In the LaBase test database, Odoo returned company fiscal fields and the customer linked to a historical order. Flutter tests check the company tax ID in print HTML and customer/company information sent to the Bluetooth channel.

## Odoo catalogue notifications

Session Guard 19.0.1.1.0 was deployed to LaBase. A waiting JSON-2 request received a new-product notification and FluPos loaded its price. Resuming from the saved cursor recovered a name/price change. An inventory adjustment arrived as a stock event and updated the quantity to 3 without downloading the whole product. Test stock was returned to zero and the product archived; FluPos removed it from the catalogue.

## Scanning, weight and receipt search

Sixteen Flutter tests and static analysis passed. The cheese example uses Odoo's COP 23.8 per gram and reproduces 375 g for COP 9,000. An existing order was located by reference. A session-state query took 67 ms on that network; checkout limits that query to 650 ms and saves the sale before synchronizing.

The debug APK was installed in the emulator. Checks covered opening the scanner from Cart, its adjustable frame, the quick-entry keypad and Bluetooth permission prompt. The automated print test verified the one-second fallback to direct printing with 58 mm width and the local code. Physical paper output was still pending at that historical point.

## Register closure, rounding and quick add

On November 13, 2026, Session Guard was installed in LaBase. Both Odoo shell and JSON-2 with the test user rejected an order for closed session 50 while session 51 remained open. A test sale retained session 51, its supplied sale time and manual price. The transaction was rolled back and no test sale remained. A historical receipt returned COP 39,552 before rounding and a COP -2 adjustment.

Fourteen Flutter tests passed, including local-only sales excluded from the pending count, closed-session rejection, COP quick keys, per-line manual prices and rounding in print HTML. Static analysis was clean.

In the Android emulator, the app was switched to English, help opened, the existing "Sin registro" product selected and a two-unit line added at COP 5,000 per unit. The debug APK included ARM32, ARM64 and x86-64.

## Original end-to-end run: November 12, 2026

Environment: Flutter 3.44.9 stable, Dart 3.12.2, Odoo 19.0, register 1/session 51, COP.

| Check | Result |
| --- | --- |
| Static analysis of `lib` and `test` | No issues |
| Flutter tests | Three passed: quantity pricing/tax/rounding, historical price and UUID, and payment selection |
| Authentication | Password authentication opened a web session. JSON-2 rejected its cookie with HTTP 401. A temporary key for the same account identified the user and allowed JSON-2 calls. |
| JSON-2 catalogue | 11 products, 6 customers, 4 categories and 2 supported payment methods before creating fixtures |
| Dart test order | Odoo order 243: paid, COP 12,050, tax COP 1,923, one line/payment. Product price changed from COP 10,123 to 12,000 before upload; the order retained 10,123. |
| Dart retry | Replaying UUID `715862a7-30b8-4235-806c-da7295d19583` through the client and native method retained ID 243. |
| Debug APK | Built/installed on x86-64 Android, 1080 × 2400. Gradle used its local cache after a distribution-download TLS error. |
| Touch flow and offline payment | Loaded catalogue, added a product, changed quantity to two, found a customer and confirmed cash in airplane mode with Wi-Fi/data disabled. |
| Persistence | Force-stop/reopen offline preserved the pending order, two units, COP 24,100 and UUID `09f8287e-0fa6-4f53-af57-06c89540629c`. |
| Android synchronization/retry | Reconnection synchronized automatically and showed zero pending. Manual retry still returned one paid order: 244, reference `My Company - 000003`. |
| Odoo amounts | Order 244: two units at COP 10,123, tax 3,847, cash 24,100, although product price had changed to 12,000 before reconnecting. |
| Refresh and filters | After refresh, the product showed COP 14,280 including tax. Selecting the "Carnes" category filtered the grid correctly. |

The cloud indicator reflects the last Odoo contact. With an empty queue, loss of connectivity becomes visible when catalogue refresh or synchronization is attempted.

### Repeat the Android recovery flow

1. Connect to an open register and confirm products, categories and customers load.
2. Disable Wi-Fi/data, add a product, change quantity, choose a test customer and confirm payment. Verify a pending order.
3. Force-stop/reopen offline. Check UUID, items and amount are retained.
4. Reconnect, wait for retry and verify the Odoo reference.
5. Query `pos.order` by UUID through JSON-2: expect one paid record with correct lines/payment; repeat synchronization.

## Password-based sign-in

The real Dart client discovered LaBase and test, rejected an incorrect password, generated a temporary key through Odoo's native wizard and downloaded 13 products. The key was revoked afterwards. The test account had one available register, so switching between two registers was not exercised in that run.

The updated x86-64 APK discovered databases in the form, selected LaBase, signed in, selected My Company and loaded its catalogue. Static analysis and the three automated tests passed.

## Catalogue, cash and refunds

Odoo returned eight thumbnails and four category colours. Variant "esencia" (ID 8) could be quoted at COP 3,900. The client retrieved 100 remote orders and reconstructed order 244's receipt. Test order 248 recorded COP 20,000 received, 14,300 net and 5,700 change. Full refund 249 was COP 14,300; retrying returned the same ID.

The debug APK built/installed, and catalogue/settings/scanner navigation was checked. Static analysis and three tests passed, including replacement of the initial keypad value, insufficient-payment rejection and change calculation. Physical barcode, sound and printer checks were still pending at this historical stage.

## Reorganization, keypad and inventory

Static analysis and three Flutter tests passed. Payment checks covered thousands separators, 000, C clearing, underpayment rejection and change. The x86-64 APK updated over its previous version; navigation order was checked for both hands. Odoo inventory for five products and a receipt's number/payment were checked. Physical printing remained outside that run.

## CursorWindow regression: November 26, 2026

- Reproduced full-row `register` read failure with an 8,388,659-byte catalogue in an isolated app on read-only Medium Phone. Blocks of at most 65,536 bytes reconstructed it exactly and retained the test pending sale/cart.
- Native SQLite tests emulate Android's row limit and cover a catalogue over 6 MiB with images/Unicode, interrupted migration/write rollback, missing blocks and stale background refresh rejection.
- The user's phone database was not accessed. Migration/recovery runs when updating and opening the app, without clearing data or uninstalling it.

## Search suggestions: November 28, 2026 (1.0.47)

The grid keeps normal search results. Corrections appear separately as "Did you mean...?" with up to three choices. Selecting one changes the query and searches again; it never adds a product automatically. Accents, word order, sizes and codes remain supported.

Domain tests cover `quajada → cuajada`, `coller → koller`, first-letter mistakes, normal results and category filtering. `ais → anís` only permits one missing interior letter in a three-letter query and requires a unique correction. If "Aids" also exists, the short suggestion is omitted. Multiple product sizes produce one term button. Suggestions do not alter numbers/units, exact references, known reference families or compact alphanumeric codes.

Widget tests cover explicit selection, corrected text, no automatic cart additions, clearing, English and long suggestions on 360 × 800:

```sh
flutter test test/product_search_test.dart test/product_search_widget_test.dart test/catalog_product_order_test.dart
```

The Android benchmark reports normal products and suggested queries separately. `aroz` can therefore return zero normal products and suggest `arroz`, instead of placing fuzzy matches in the grid as 1.0.46 did. Historical [startup measurements](tool/STARTUP_BENCHMARK.md) retain their original meaning; full startup was not remeasured for this change. No migration or Odoo addon update was needed.

## Category icons: November 28, 2026 (1.0.48)

The avatar check previously accepted image strings only and rejected local references introduced in 1.0.46. It now supports both through the existing loader. The setting remains unchanged; categories without images display just their names.

Regression tests persist real PNGs in SQLite, mount the sale screen and check parent/two descendant icon levels, no reads for hidden images, cache reconstruction and offline redisplay. Other checks cover original image format and the visibility switch. No schema migration was needed.

## Receipt buttons: November 29, 2026 (1.0.49)

Print receipt and New order share the width, with minimum height 76, 28-pixel icons, 18-pixel text and a 12-pixel gap. Existing colours/actions remain. `test/widget_test.dart` checks 360 × 640 accessibility and placement before the receipt.

## Icon priority: November 29, 2026 (1.0.50)

Visible category icons have priority over queued product photos. Opening descendants promotes their icons; an already active photo read completes normally. Requests from the same build cycle are grouped, and shared images are promoted without duplicate reads. Limits remain two concurrent reads, 64 cache entries/4 MiB and 32 pending photos; incoming photos do not evict icon requests.

`test/catalog_images_test.dart` controls reads to verify queue order, promotion of queued/active requests, 40 icons against 70 photos and cache cleanup without later deadlocks. Screen tests keep the product usable during icon load and request its photo afterwards. Offline/descendant tests remain. No schema change or prefetch of closed descendants was introduced.

## Remote orders offline: November 30, 2026 (1.0.51)

Socket, timeout and interrupted HTTP errors on Recent Odoo orders show a friendly disconnected message, connection guidance and Retry. Retry keeps a loading state and the original ticket/search, and repeats the query rather than a sale/refund. Receipt/refund/print notices use the same connection-aware wording.

Widget tests cover retry/loading, receipt search, local order lookup, permissions/session errors, English and connection loss while opening a receipt. The query-state update was corrected so `setState` does not receive a callback returning a Future.

## Scanner trigger: December 3, 2026 (1.0.52)

The default on-tap mode keeps the preview for aiming but processes one code per Scan activation. Any decoded code ends the read, including unknown/unavailable products. Reads can be cancelled and originally expired after four seconds. A new tap intentionally adds another unit without the automatic mode's repeat delay.

Settings also offer hold-to-scan and automatic modes. Accessibility/keyboard activation permits a single read in hold mode. Sounds, vibration, adjustable frame, last-product card and cart controls remain. At this revision the trigger followed the dominant hand; Return to cart stayed underneath.

Changing order, moving/resizing the frame, backgrounding or interacting with the product card pauses reading. Late lookup responses cannot add to another order or after returning to the app. Weighed-quantity entry also pauses reading until reactivated.

Migration 15 adds only `settings.scanner_mode`, defaulting missing/unknown settings to on-tap. Persistence tests cover migration/reopening all modes. Mock-camera tests cover one-shot behaviour, duplicates, errors/cancel/expiry, gesture release/cancel, pause/resume, order/lifecycle changes, the frame and weighed-product entry.

## Trigger duration/position: December 3, 2026 (1.0.53)

Scan is centred for either hand. On-tap timeout defaults to eight seconds and can be configured from 3 to 30 in one-second increments. Hold/automatic modes are not limited by that setting. Finding a code still stops the read immediately.

Migration 16 adds `settings.scanner_seconds`; missing/invalid values use eight seconds. Tests cover reopening, bounds, centred buttons and a twelve-second mock-camera timeout.

## Tap to focus: December 4, 2026 (1.0.54)

A short preview tap requests focus at that point and shows a circle for one second, inside or outside the frame. Dragging still moves the frame and does not request focus. Preview taps do not activate or cancel barcode reading; other controls retain their actions.

`MobileScannerController.setFocusPoint` from mobile_scanner 7.5.0 uses normalized local coordinates. Unsupported/failed focus shows a notice without blocking scanning. Mock-camera tests cover coordinates, gestures, active reads, failures and late responses after closing. Optical performance requires a phone camera check.

## Checkout recovery: December 9, 2026 (1.0.55)

Cart writes previously ran without a queue or lock retries, and checkout did not wait for them before validation. Without the original phone logs this does not prove the cause of the reported incident.

Full cart snapshots are now saved in order with bounded SQLITE_BUSY/SQLITE_LOCKED retries. Checkout saves and awaits the current snapshot before session/permission checks. A failed write blocks confirmation, keeps the in-memory cart and reports the error; later saves remain possible.

Sale insertion and cart replacement remain one transaction. Only a fully rolled-back local sqflite transaction is retried, using the same UUID. No timeout abandons a write that might still be running, and this layer does not replay server requests. Connection/register changes are blocked while checkout displays saving-cart, checking-sale and saving-sale stages.

`checkout_recovery_test.dart` uses Register and the real sqflite transaction manager backed by a test SQLite file. Seven cases cover ordered slow writes and pre-validation failure; ticket insertion, cart replacement and commit failures; write/commit locks without duplication; recovery after failure while retaining other carts; and double activation during saving. Reopening the file verifies the saved cart or sale. These are simulated interruptions, not a reproduction on the user's phone.
