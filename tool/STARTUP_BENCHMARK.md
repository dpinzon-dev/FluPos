# Startup measurements

The tool runs `Register.open()` on Android using real SQLite and secure storage. Package `com.flupos.startupbench` is separate from FluPos/FluPos+. It checks its package before seeding data. It never uses a real Odoo server: a `127.0.0.1` stub delays identity by 400 ms and rejects synchronization writes.

These are historical measurements. The documentation/repository reorganization did not run a new performance benchmark.

## November 27, 2026 results

Android 17, Medium Phone emulator, release AOT x86_64. Synthetic data: 600 products with about 9.4 MiB of encoded images and 3,000 synced tickets, 30 lines each. Both APKs retained the same data. Six process starts per variant alternated blocks of three: before, after, before, after. No builds ran during measurement.

| Median of six starts | Before | After |
| --- | ---: | ---: |
| `Register.open()` | 1,948.87 ms | 1,383.76 ms |
| Maximum observed RSS during loading | 292.41 MiB | 229.95 MiB |
| Largest UI timer interval | 207.5 ms | 148 ms |

Recovery improved 29.0%; observed RSS fell 62.45 MiB (21.4%). Individual times:

- Before: 2,052.20; 1,887.82; 1,890.30; 2,093.60; 1,992.01; 1,905.73 ms.
- After: 1,791.37; 1,393.23; 1,374.28; 1,787.89; 1,256.30; 1,191.52 ms.

The baseline was 1.0.43 with identical stage instrumentation, before parallel recovery, demand-loaded tickets and large-catalogue decoding in another isolate. History took 738–812 ms before and 602–842 ms afterwards, but now overlapped credential/access checks and retained encoded tickets.

This measures register-data recovery, not icon tap to a rendered catalogue. Flutter engine creation and card rendering are excluded. RSS is the whole process, not just the Dart heap; the timer indicates pauses, not frame profiling. Initial optimized-APK starts still showed 482–505 ms SQLite-opening pauses. Emulator results with simulated latency do not replace phone measurements.

## Paged history (1.0.45)

Startup reads only unsent local orders needing attention, states 0, 1, 2 and 3. Synced/discarded tickets load on entering Orders in pages of 50 sorted by date and local sequence. Searches query SQLite, including old local codes. Refund lookup loads its records independently of visible pages. Migration 13 adds two indexes and retains tickets, catalogue and carts.

The same emulator and 600-product/3,000-ticket data set were used in release. One warm-up per variant and the index-update cost were excluded.

| Median of three starts | 1.0.44 | 1.0.45 |
| --- | ---: | ---: |
| `Register.open()` | 1,462.23 ms | 1,100.41 ms |
| History/pending stage | 635.82 ms | 15.52 ms |
| Maximum observed RSS | 219.59 MiB | 190.34 MiB |

Recovery improved another 24.7% in this run. Before: 1,380.88 / 1,545.20 / 1,462.23 ms. After: 992.13 / 1,100.41 / 1,462.23 ms. Catalogue-read variance remained, especially the third after sample. These are indicative data-recovery results, not a user-phone or complete Flutter startup measurement.

All three after samples ended `open()` with zero historical tickets in memory, 3,000 persisted tickets, 50 in the first page and one match for oldest code `POS/0`. First-page queries took 13.92–17.60 ms. `FLUPOS_BENCH_PAGE` records these checks outside startup timing/RSS sampling.

## Demand-loaded images and search (1.0.46)

Compared 1.0.45/1.0.46 in release AOT x86_64, Android 17, Medium Phone, without concurrent builds/tests. Local data: 600 products, each with a distinct 16 KiB encoded image, and 3,000 synced 30-line tickets. The 400 ms identity check remained; the optimization does not bypass authentication. Seeding and one warm-up per variant were excluded, followed by five complete process restarts before and five after.

| Median of five starts | 1.0.45 | 1.0.46 |
| --- | ---: | ---: |
| `Register.open()` | 1,153.68 ms | 762.96 ms |
| Catalogue read | 474.01 ms | 44.38 ms |
| Catalogue decode | 82.99 ms | 1.19 ms |
| Maximum observed RSS | 192.23 MiB | 121.84 MiB |
| Largest timer interval | 131 ms | 139 ms |

Recovery improved 33.9%; RSS fell 70.39 MiB (36.6%). Median maximum timer pause did not improve, so this is not a claim that every pause/frame improved. Individual times:

- Before: 1,100.015; 1,271.506; 1,153.683; 1,114.044; 1,160.438 ms.
- After: 1,022.394; 735.651; 755.364; 762.960; 1,040.695 ms.

Product/category images reside in separate local tables, in chunks up to 64 KiB. Initial catalogue data contains references. Visible cards request images with at most two concurrent reads and a bounded cache, without needing network access. Each after sample requested six images, recovered all six and retained all 600 stored images. Additional image reads took 23.22–77.89 ms (median 47.62 ms), outside `open()`/RSS measurement and excluding bitmap drawing. Synthetic images measure bytes/reads, not visual quality. A separate widget test uses real PNGs to check visible-card loading without decoding the entire catalogue.

Migration 14 extracts images from existing cache transactionally; its one-time cost was excluded. SQLite tests check catalogue/prices/orders/carts retained, rollback and stale background-refresh rejection. History still returned 50 tickets per page, with 3,000 retained and the oldest searchable.

Each query also ran 50 times per process start. Values below are medians across process starts of each query's median, in microseconds:

| Query | Before | After | Matches before → after |
| --- | ---: | ---: | ---: |
| `queso campesino` | 197 | 71 | 1 → 1 |
| `campesino queso` | 210 | 68 | 0 → 1 |
| `almidon` | 229 | 105 | 0 → 1 |
| `cafe` | 170 | 67 | 0 → 1 |
| `aroz` | 172 | 81 | 0 → 1 fuzzy |
| `queso 250` | 149 | 43 | 0 → 0 |
| `REF-1` | 275 | 11 | 111 → 1 exact |
| `producto 590` | 142 | 43 | 1 → 1 |

The first after search builds a reusable local index and took a median 5.29 ms; the earlier instrumentation did not separate that cost. These are fixture-specific results, not a latency guarantee. At that revision, fuzzy results appeared only without normal matches, allowed one edit in words of four or more letters, and were labelled. Numbers, recognized units and codes stayed strict; products were never automatically added.

These numbers cover process-restart data recovery, not icon tap to an interactive rendered catalogue. Whole-process RSS and emulator timings must be checked on the user's phone with its own data. Later 1.0.47 suggestions changed how fuzzy results are presented; historical 1.0.46 figures remain unchanged.

## Run the benchmark

With SDK, JDK, Flutter and Gradle cache configured, run from `android`:

```powershell
.\gradlew.bat -I ../tool/startup_benchmark.gradle :app:assembleRelease --offline --console=plain '-Ptarget-platform=android-x64' '-Ptarget=tool/startup_benchmark.dart'
```

Check `aapt dump badging` reports `com.flupos.startupbench`. Install only on the emulator. The first run seeds data and writes `FLUPOS_BENCH_SEEDED`; exclude it from measurements. Later runs emit `FLUPOS_BENCH_RESULT` with stage timings, maximum timer interval, RSS and recovered counts.

```powershell
adb -s emulator-5554 install -r ../build/app/outputs/apk/release/app-release.apk
adb -s emulator-5554 shell am start -W -n com.flupos.startupbench/com.flupos.flu_pos.MainActivity
adb -s emulator-5554 logcat -d -s flutter:I
# Fully stop and restart the process for every sample:
adb -s emulator-5554 shell am force-stop com.flupos.startupbench
adb -s emulator-5554 logcat -c
adb -s emulator-5554 shell am start -W -n com.flupos.startupbench/com.flupos.flu_pos.MainActivity
```

`Register(onStartupStage: ...)` records stage names/durations only. Debug/profile also emits `FluPos startup:` DevTools timeline events. The normal release APK does not collect these metrics.

Build the distributable app again without `-I`/`-Ptarget`, and verify its FluPos/FluPos+ package before copying the APK into `dist`.
