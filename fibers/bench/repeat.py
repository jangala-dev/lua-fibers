#!/usr/bin/env python3
"""Repeat the existing Fibers workload benchmarks and retain the raw evidence.

The benchmark's os.clock() CPU time is not a cross-machine release threshold.
Use deterministic tests/work.lua as the semantic and allocation-work ratchet.
"""
import argparse
import datetime
import json
import platform
import statistics
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = {
    'always': (500, 2000),
    'buffered': (250, 1000),
    'joint': (250, 1000),
    'rendezvous': (250, 1000),
    'mailbox_block': (250, 1000),
    'mailbox_reject': (250, 1000),
}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--repeats', type=int, default=3)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--tag', default='unnamed')
    args = p.parse_args()
    if args.repeats < 1:
        p.error('repeats must be positive')
    results = []
    for name, sizes in CASES.items():
        for count in sizes:
            readings = []
            for _ in range(args.repeats):
                proc = subprocess.run(
                    ['./tools/run-lua', 'bench/run.lua', name, str(count)],
                    cwd=ROOT, text=True, stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE, timeout=90, check=True)
                fields = proc.stdout.strip().split()
                if len(fields) != 4 or fields[0] != name:
                    raise ValueError(f'unexpected benchmark result: {proc.stdout!r}')
                readings.append({
                    'operations': int(fields[1]),
                    'cpu_seconds': float(fields[2]),
                    'operations_per_cpu_second': float(fields[3]),
                })
            median = statistics.median(x['operations_per_cpu_second'] for x in readings)
            results.append({'case': name, 'iterations': count, 'samples': readings,
                            'median_operations_per_cpu_second': median})
            print(f'{name:18} {count:5d}  {median:12.0f} operations/CPU second (median)')
    result = {
        'tag': args.tag,
        'timestamp_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'system': platform.platform(),
        'machine': platform.machine(),
        'python_version': platform.python_version(),
        'lua_launcher': './tools/run-lua (currently texlua)',
        'repeats': args.repeats,
        'interpretation': 'Local CPU baseline only; not a portable CI latency threshold',
        'results': results,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2) + '\n')


if __name__ == '__main__':
    main()
