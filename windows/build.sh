#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
out=${1:-"$root/../build"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
zig=${ZIG:-$(command -v zig || true)}
if [[ -z "$zig" ]] || ! command -v "$zig" >/dev/null; then
    echo "Install Zig 0.13+ from https://ziglang.org/download/ and set ZIG or PATH." >&2
    exit 1
fi
if [[ "$zig" == */* ]]; then zig="$(cd "$(dirname "$zig")" && pwd)/$(basename "$zig")"; fi
disk=${ANO_DISK:-"$root/.."}
export ZIG_GLOBAL_CACHE_DIR=${ZIG_GLOBAL_CACHE_DIR:-"$disk/.cache/zig-global"}
export ZIG_LOCAL_CACHE_DIR=${ZIG_LOCAL_CACHE_DIR:-"$disk/.cache/zig-local"}
export TMPDIR=${TMPDIR:-"$disk/.cache/ano-tmp"} PYTHONDONTWRITEBYTECODE=1
mkdir -p "$TMPDIR" "$ZIG_GLOBAL_CACHE_DIR" "$ZIG_LOCAL_CACHE_DIR"
work=$(mktemp -d "$TMPDIR/build.XXXXXX")
trap 'rm -f "$work/app.res" "$work/ANO-Win.exe" && rmdir "$work"' EXIT
cd "$root/Sources"
if [[ ! -f app.ico ]]; then python3 ../make_icon.py; fi
"$zig" rc -- resource.rc "$work/app.res"
flags=(-DUNICODE -D_UNICODE)
"$zig" c++ -target x86_64-windows-gnu -std=c++17 -O2 -s -Wall -Wextra -Werror \
  "${flags[@]}" -Wl,--subsystem,windows WinUI.cpp "$work/app.res" \
  -luser32 -lgdi32 -lgdiplus -lopengl32 -lsetupapi -ladvapi32 -lcomdlg32 -lcomctl32 -lshell32 -lole32 \
  -o "$work/ANO-Win.exe"
mv "$work/ANO-Win.exe" "$out/ANO-Win.exe"
file "$out/ANO-Win.exe"
