#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
disk=${ANO_DISK:-"$PWD/.."}
export TMPDIR=${TMPDIR:-"$disk/.cache/ano-tmp"}
export CLANG_MODULE_CACHE_PATH=${CLANG_MODULE_CACHE_PATH:-"$disk/.cache/ano-clang"}
export PYTHONDONTWRITEBYTECODE=1
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"
work=$(mktemp -d "$TMPDIR/tests.XXXXXX")
trap 'rm -rf "$work"' EXIT
cmp Sources/quad_mesh_data.h ../assets/quad_mesh_data.h
echo "PASS byte-identical mesh header"
host=("${CXX:-clang++}" -std=c++17 -Wall -Wextra -Werror Tests/test_ano_win.cpp)
if [[ $(uname -s) == Darwin ]]; then
    clang -std=c11 -Wall -Wextra -Werror -c ../macos/Tests/reference_encoder.c -o "$work/encoder.o"
    host+=(-DANO_TEST_SENDER "$work/encoder.o")
fi
"${host[@]}" -o "$work/host"
"$work/host"
if [[ $(uname -s) == Darwin ]]; then
    swiftc -warnings-as-errors -module-cache-path "${SWIFT_MODULECACHE_PATH:-$disk/.cache/ano-swift}" \
        ../macos/Sources/ANOProtocol.swift Tests/main.swift -o "$work/reference"
    "$work/reference" | "$work/host" --swift-reference
fi
./build.sh "$work"
python3 Tests/audit_pe.py "$work/ANO-Win.exe"
