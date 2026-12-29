"""Measure isolated catalogue-image widgets on Android; never uses Odoo data."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = 'com.flupos.imagebench'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--adb', default='adb')
    parser.add_argument('--device', required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--processes', type=int, default=3)
    args = parser.parse_args()
    if args.processes < 1:
        parser.error('--processes must be positive')

    def adb(*arguments):
        return subprocess.check_output(
            [args.adb, '-s', args.device, *arguments], timeout=40,
        ).decode('utf-8', errors='replace')

    results = []
    process = 0
    seeded = False
    while process < args.processes:
        adb('shell', 'am', 'force-stop', PACKAGE)
        adb('shell', 'am', 'start', '-W', '-n',
            PACKAGE + '/com.flupos.flu_pos.MainActivity')
        pid = adb('shell', 'pidof', PACKAGE).strip().split()[0]
        deadline = time.monotonic() + 180
        last_count = -1
        while time.monotonic() < deadline:
            log = adb('logcat', '-d', '--pid=' + pid, '-s', 'flutter:I')
            if 'FLUPOS_IMAGE_BENCH_SEEDED' in log:
                if seeded:
                    raise RuntimeError('Fixture was unexpectedly seeded twice')
                seeded = True
                print('Fixture seeded; excluding this process.', flush=True)
                break
            lines = [
                line.split('FLUPOS_IMAGE_BENCH_RESULT ', 1)[1]
                for line in log.splitlines()
                if 'FLUPOS_IMAGE_BENCH_RESULT ' in line
            ]
            if len(lines) != last_count:
                print(f'Process {process + 1}: {len(lines)}/10 phases', flush=True)
                last_count = len(lines)
            if 'FLUPOS_IMAGE_BENCH_DONE' in log:
                data = [dict(json.loads(line), process_start=process + 1)
                        for line in lines]
                assert len(data) == 10
                for item in data:
                    assert item['requested_images'] == item['loaded_images'] == item['rendered_photos'] == 6
                    assert item['first_frame_image_area_names'] == (6 if item['variant'] == 'after' else 0)
                    assert item['first_frame_labels_below_images'] == 6
                results += data
                process += 1
                break
            time.sleep(.75)
        else:
            raise RuntimeError('Timed out; no performance result accepted')

    keys = [
        'first_catalog_frame_ms', 'first_bytes_ms', 'all_bytes_ms',
        'first_photo_frame_ms', 'all_photo_frames_ms', 'maximum_rss_bytes',
        'build_median_ms', 'raster_median_ms',
    ]
    summary = {}
    for variant in ['before', 'after']:
        samples = [r for r in results
                   if r['variant'] == variant and not r['warmup']]
        assert len(samples) == 4 * args.processes
        summary[variant] = {
            'samples': len(samples),
            **{key: statistics.median(r[key] for r in samples) for key in keys},
        }
    output = {
        'method': (
            f'One release AOT APK; {args.processes} process starts, '
            '1 warm-up per variant per process, 4 paired samples per variant '
            'per process; decoded-image and loader caches reset per sample; '
            'SQLite/OS page caches not flushed.'
        ),
        'device': adb('shell', 'getprop', 'ro.product.model').strip(),
        'android': adb('shell', 'getprop', 'ro.build.version.release').strip(),
        'fixture_products': 600,
        'fixture_stored_base64_bytes': results[0]['stored_base64_bytes'],
        'baseline_widgets_revision': '3751cb070a66f5d347ae11177f0f6bded7cc03a3',
        'summary': summary, 'results': results,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(output, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'result_file': str(args.output), 'summary': summary},
                     indent=2), flush=True)


if __name__ == '__main__':
    main()

