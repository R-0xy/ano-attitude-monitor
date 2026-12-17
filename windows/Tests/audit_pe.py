"""Read PE32+ directories directly. No objdump, pefile or target execution."""
import re
import struct
import subprocess
import sys
from pathlib import Path


def check(ok, msg):
    if not ok:
        raise SystemExit("FAIL: " + msg)


def inspect(path):
    blob = path.read_bytes()

    def read(offset, fmt):
        return struct.unpack_from("<" + fmt, blob, offset)

    pe, = read(0x3C, "I")
    check(blob[:2] == b"MZ" and blob[pe:pe+4] == b"PE\0\0", "PE signature")
    machine, count, opt_size, flags = read(pe+4, "HH12xHH")
    opt = pe + 24
    check(machine == 0x8664 and flags & 2 and not flags & 0x2000, "AMD64 executable")
    check(read(opt, "H") == (0x20b,) and read(opt+68, "H") == (2,), "PE32+ GUI")
    check(read(opt+108, "I")[0] >= 14 and opt_size >= 224, "directories")
    sections = [read(opt+opt_size+40*i+8, "IIII") for i in range(count)]

    def offset(rva):
        for _, address, size, start in sections:
            if address <= rva < address + size:
                return start + rva - address
        raise ValueError("unmapped RVA %x" % rva)

    def directory(i):
        return read(opt+112+8*i, "II")

    check(directory(13) == (0, 0), "unexpected delay imports")
    imports, size = directory(1)
    dlls = set()
    for i in range(0, size, 20):
        desc = read(offset(imports+i), "5I")
        if not any(desc):
            break
        pos = offset(desc[3])
        dlls.add(blob[pos:blob.index(0, pos)].decode("ascii").lower())
    else:
        raise ValueError("missing import terminator")
    allowed = {s + ".dll" for s in
               "kernel32 user32 gdi32 gdiplus opengl32 setupapi comdlg32 comctl32 advapi32 shell32 ole32 msvcrt".split()}
    unexpected = {s for s in dlls-allowed if not re.fullmatch(r"api-ms-win-[a-z0-9-]+\.dll", s)}
    check(not unexpected, "non-system imports " + repr(unexpected))
    check({"kernel32.dll", "user32.dll", "opengl32.dll", "gdiplus.dll", "setupapi.dll"} <= dlls,
          "required imports missing")

    base = offset(directory(2)[0])

    def entries(branch):
        pos = base + branch
        n = sum(read(pos+12, "HH"))
        for i in range(n):
            yield read(pos+16+8*i, "II")

    def resources(branch):
        for _, node in entries(branch):
            if node >> 31:
                yield from resources(node & 0x7fffffff)
            else:
                addr, length = read(base+node, "II")
                start = offset(addr)
                yield blob[start:start+length]

    types = {k: list(resources(v & 0x7fffffff)) for k, v in entries(0)}
    check(len(types[3]) == 6, "icon count")
    group = types[14][0]
    check([group[i] or 256 for i in range(6, len(group), 14)] == [16,32,48,64,128,256], "icon sizes")
    check(b"PerMonitorV2" in types[24][0] and b"Common-Controls" in types[24][0], "manifest")
    check(struct.pack("<4I", 0xfeef04bd, 0x10000, 0x10000, 0) in types[16][0], "version")
    print(f"PASS {path.name}: {len(blob):,} bytes, PE32+ AMD64 GUI, 6 icons, DPI manifest, 1.0.0.0")
    print(f"PASS {len(dlls)} imports, 0 non-system DLLs:", ", ".join(sorted(dlls)))
    return blob


if __name__ == "__main__":
    path = Path(sys.argv[1])
    blob = inspect(path)
    output = subprocess.check_output(["strings", str(path)])
    for token in ("libstdc++", "libgcc_s", "libwinpthread", "python3", "/Users/", "/Volumes/"):
        for encoding in ("utf-8", "utf-16le"):
            check(token.encode(encoding) not in blob + output, "embedded runtime or local path")
    print("PASS no embedded runtime or local path markers")
