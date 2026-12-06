#!/bin/sh
# Time statement construction. Run from anywhere.
set -eu
cd "$(dirname "$0")/.."

echo "framework,workload,ns_per_op,ops_per_sec"
zig build bench -Doptimize=ReleaseFast

npm install --silent --prefix bench/js
node bench/js/run.mjs
node bench/js/more.mjs

if [ ! -x bench/py/.venv/bin/python ]; then
  python3 -m venv bench/py/.venv
fi
bench/py/.venv/bin/pip install --quiet --disable-pip-version-check -r bench/py/requirements.txt
bench/py/.venv/bin/python bench/py/run.py
bench/py/.venv/bin/python bench/py/more.py

(cd bench/go && go run .)
