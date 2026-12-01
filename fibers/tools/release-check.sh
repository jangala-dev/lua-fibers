#!/bin/sh
# Check both packages in the bundled Fibers–Worlds distribution.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
(cd "$ROOT/fibers" && make test && make examples)
(cd "$ROOT/worlds" && make full-check)
