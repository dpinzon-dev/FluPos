# Catalogue image placeholders (1.0.59)

The image area now draws the product name on a native Flutter colour background while its photograph loads. A readable `color_hex` field from Product Image Generator takes precedence; otherwise a repeatable pseudo-random colour is assigned from the product ID. Invalid or unavailable colours use the same fallback. No PNG is generated on the phone. The placeholder remains until the first decoded image frame, including when SQLite has already returned the encoded bytes.

Product/category images still use the existing demand loader, two concurrent reads, category priority, bounded memory cache and SQLite chunk storage. Optional colour metadata is discovered during catalogue refresh, rather than by each card. Existing catalogues receive a background refresh to obtain the new metadata.

## Measured results

[Raw samples and summary](../docs/benchmarks/image_loading_1.0.59.json) were collected on the Medium Phone emulator, Android 17, x86-64 release AOT, with 2 GiB of guest RAM. The fixture contains 600 distinct valid 128 by 128 PNGs, stored as 13,895,256 bytes of base64 in real SQLite. Six cards are displayed.

A single isolated APK contains the original image widgets from revision `3751cb070a66f5d347ae11177f0f6bded7cc03a3` and the new widgets. The original snapshots in `image_benchmark_baseline/` match that revision byte for byte after line-ending normalization. Each of three process starts excludes one warm-up for each variant and then measures four alternating before/after pairs: 12 accepted samples per variant. Decoded-image and loader caches are cleared between samples; SQLite and OS page caches are not flushed. No builds or tests ran during collection.

| Median | Before | After |
| --- | ---: | ---: |
| First catalogue UI frame | 15.53 ms | 15.28 ms |
| Named placeholders in image areas in that frame | 0 of 6 | 6 of 6 |
| Existing name labels below image areas | 6 of 6 | 6 of 6 |
| First photo in the rendered tree | 50.98 ms | 49.28 ms |
| All six photos in the rendered tree | 81.74 ms | 81.93 ms |
| All six encoded images read/decoded from base64 | 51.28 ms | 49.99 ms |
| Per-sample median UI build duration | 0.74 ms | 0.80 ms |
| Per-sample median raster duration | 14.28 ms | 15.43 ms |
| Maximum sampled process RSS | 127.09 MiB | 125.48 MiB |

The result demonstrates earlier useful content **inside the image area**, not faster photograph loading. All-photo completion was effectively unchanged at about 82 ms, and the first catalogue frame was also effectively unchanged. Names below the pictures were already available in the old design. Small timing/RSS differences are not evidence of a startup or memory optimization; raster work was slightly higher in this emulator run.

A separate [runner reproduction check](../docs/benchmarks/image_loading_1.0.59_crosscheck.json), with four additional samples per variant, measured 77.14 ms before and 80.99 ms after for all six photographs. It confirms that the result should not be presented as a photograph-loading speedup.

These measurements start immediately before the card grid is mounted, after database opening and fixture setup. They exclude engine creation, authentication, catalogue recovery, network synchronization, and actual icon-tap-to-screen latency. A post-frame callback inspects the rendered widget tree; it is not a display-photodiode measurement. Frame timings come from Flutter's release frame callback, and RSS is the whole process. Synthetic images and an emulator do not establish performance on a physical phone or a different catalogue.

## Reproduction

The benchmark package is `com.flupos.imagebench`, with a separate database. Its Dart entrypoint rejects any production package path. The first process seeds the fixture and is excluded automatically. The native background-register callback is a no-op that completes its job; there is no Odoo connection.

From the repository root, with an Android emulator, SDK/JDK and cached dependencies available:

```powershell
./android/gradlew.bat -p android -I ../tool/catalog_image_benchmark.gradle :app:assembleRelease '-Ptarget=tool/catalog_image_benchmark.dart' '-Ptarget-platform=android-x64' '-Pkotlin.incremental=false' '-Pkotlin.compiler.execution.strategy=in-process'
aapt dump badging build/app/outputs/apk/release/app-release.apk
# Verify package name com.flupos.imagebench before installing.
adb -s emulator-5554 install -r build/app/outputs/apk/release/app-release.apk
python tool/run_catalog_image_benchmark.py --device emulator-5554 --output image_loading_local.json
```

The runner accepts `--adb PATH` when platform-tools are not on PATH. The output path is explicit so repeated experiments do not overwrite the historical report. The runner checks six image requests, six recovered photographs, and the expected placeholder/name counts for every accepted sample.

Build the distributable app again with `lib/main.dart`, without the benchmark init script. Verify its production package ID, version and signature before distributing it; the benchmark APK is not an application release.
