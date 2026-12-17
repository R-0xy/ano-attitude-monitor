#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/.test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
cc=(clang -mmacosx-version-min=13.0 -std=c11 -Wall -Wextra -Werror)
"${cc[@]}" Tests/MeshTests.c -o "$tmp/mesh"
clang++ -x c++ -std=c++17 -Wall -Wextra -Werror -fsyntax-only Tests/MeshTests.c
"$tmp/mesh"
"${cc[@]}" -c Tests/reference_encoder.c -o "$tmp/encoder.o"
swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors -import-objc-header Tests/reference_encoder.h \
    Sources/{SerialEngine,ANOProtocol,ANOViewModel}.swift Tests/ANOProtocolTests.swift \
    "$tmp/encoder.o" -o "$tmp/check"
"$tmp/check"
swiftc -target "$(uname -m)-apple-macosx13.0" -warnings-as-errors -DANO_GUI_TEST -import-objc-header Sources/SerialBridge.h \
    Sources/*.swift Tests/DashboardTests.swift -o "$tmp/ui-check"
"$tmp/ui-check"
if [[ ${1:-} == --capture ]]; then
    bundle="$PWD/../build/ANO-Mac.app/Contents"
    cmp ../assets/QuadModel.usdz "$bundle/Resources/QuadModel.usdz"
    "${cc[@]}" -DCAPTURE Tests/reference_encoder.c -o "$tmp/send"
    for mode in frame full; do
        "$tmp/send" "$bundle/MacOS/ANO-Mac" "$tmp" "$mode"
    done
    mkdir -p ../docs
    for page in frame status waveform inspector; do
        cp "$tmp/screenshot-$page.png" ../docs/
    done
fi
