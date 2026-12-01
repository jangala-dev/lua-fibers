#!/bin/sh
# Run every numbered tutorial as its own process to detect leaked context and
# cross-example dependencies. Invoke from anywhere in the distribution.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
count=0
cd "$ROOT"
for f in examples/tutorial/[0-9][0-9]_*.lua; do
  ./tools/run-lua "$f"
  count=$((count + 1))
done
if [ "$count" -ne 29 ]; then
  echo "Expected 29 numbered tutorial programmes, found $count" >&2
  exit 1
fi
printf 'PASS tutorial: %s programmes\n' "$count"

# Separate Stream examples exercise a transactional buffer and a real File.
stream_count=0
for f in examples/streams/[0-9][0-9]_*.lua; do
  ./tools/run-lua "$f"
  stream_count=$((stream_count + 1))
done
if [ "$stream_count" -ne 2 ]; then
  echo "Expected two Stream examples" >&2
  exit 1
fi
printf 'PASS Stream examples: %s programmes\n' "$stream_count"
