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

if ! command -v cargo >/dev/null 2>&1; then
  export RUSTUP_HOME="$PWD/bench/toolchains/rustup"
  export CARGO_HOME="$PWD/bench/toolchains/cargo"
  if [ ! -x "$CARGO_HOME/bin/cargo" ]; then
    mkdir -p bench/toolchains
    curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs -o bench/toolchains/rustup-init.sh
    sh bench/toolchains/rustup-init.sh -y --no-modify-path --profile minimal --default-toolchain stable
    rm -f bench/toolchains/rustup-init.sh
  fi
  PATH="$CARGO_HOME/bin:$PATH"
  export PATH
fi
cargo run --release --quiet --manifest-path bench/rs/Cargo.toml

orm_inc=bench/cpp/third_party/sqlite_orm-1.9.1/include
if [ ! -f "$orm_inc/sqlite_orm/sqlite_orm.h" ]; then
  mkdir -p bench/cpp/third_party
  curl -fsSL -o bench/cpp/third_party/sqlite_orm-1.9.1.tar.gz \
    https://github.com/fnc12/sqlite_orm/archive/refs/tags/v1.9.1.tar.gz
  tar -xzf bench/cpp/third_party/sqlite_orm-1.9.1.tar.gz -C bench/cpp/third_party
  rm -f bench/cpp/third_party/sqlite_orm-1.9.1.tar.gz
fi
orm_bin=bench/cpp/sqlite_orm-bench
if [ ! -x "$orm_bin" ] || [ bench/cpp/main.cpp -nt "$orm_bin" ]; then
  c++ -std=c++17 -O3 -DNDEBUG -isystem "$orm_inc" -o "$orm_bin" bench/cpp/main.cpp -lsqlite3
fi
"$orm_bin"
