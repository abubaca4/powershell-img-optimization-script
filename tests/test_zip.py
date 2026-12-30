"""Run with python tests/test_zip.py [path/to/ect.exe] and PowerShell 7."""
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

root = Path(__file__).resolve().parents[1]
exe = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "ect/ect.exe"
payload = b"compress me!\n" * 10000
legacy = "книга.txt".encode("cp866")
unicode_name = "книга.txt"


def fixture(path, mode):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED, compresslevel=1) as archive:
        archive.comment = b"test"
        archive.writestr("folder/", b"")
        entry = zipfile.ZipInfo("xxxxx.txt")
        crc = zlib.crc32(legacy) ^ (mode == "invalid")
        data = struct.pack("<BI", 1, crc) + unicode_name.encode()
        entry.extra = struct.pack("<HH", 0x7075, len(data)) + data
        archive.writestr(entry, payload, zipfile.ZIP_DEFLATED, 1)
        archive.writestr("folder/日本語📚.txt", payload[::-1])
        archive.writestr("ascii.txt", b"ascii")
        archive.writestr("old/xxxxx.txt", b"legacy")
    raw = path.read_bytes().replace(b"xxxxx.txt", legacy)
    if mode in ("local", "central"):
        pos = raw.find(entry.extra) if mode == "central" else raw.rfind(entry.extra)
        raw = raw[:pos] + b"\xfe\xca" + raw[pos + 2:]
    path.write_bytes(raw)
    return raw


def verify(path, original):
    raw = path.read_bytes()
    assert len(raw) < len(original)
    with zipfile.ZipFile(path) as archive:
        assert archive.namelist() == ["folder/", unicode_name, "folder/日本語📚.txt", "ascii.txt",
                                      "old/" + legacy.decode("cp437")]
        assert not archive.infolist()[-1].flag_bits & 0x800
        assert archive.read(unicode_name) == payload
        assert archive.read("folder/日本語📚.txt") == payload[::-1]
        assert archive.testzip() is None
        info = archive.getinfo(unicode_name)
        assert info.flag_bits & 0x800
        assert struct.unpack_from("<H", raw, info.header_offset + 6)[0] & 0x800


with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    (work / "ect").mkdir()
    shutil.copyfile(exe, work / "ect/ect.exe")
    for script in ("Core-Optimizer.ps1", "ect_zip_opt.ps1", "Preprocess-Zip.ps1",
                   "Validate-Zip.ps1", "Zip-Headers.ps1"):
        shutil.copyfile(root / script, work / script)
    src, dest = work / "архивы тест", work / "out"
    src.mkdir()
    originals = {mode + ".zip": fixture(src / (mode + ".zip"), mode)
                 for mode in ("both", "central", "local", "invalid")}
    cmd = ["pwsh", "-NoProfile", "-File", work / "ect_zip_opt.ps1", src, "-j", "2", "-VerboseOutput"]
    subprocess.run(cmd + ["-OutputPath", dest], check=True)
    for name, raw in originals.items():
        assert (src / name).read_bytes() == raw
        if name == "invalid.zip":
            assert not (dest / name).exists()
        else:
            verify(dest / name, raw)
    optimized = (dest / "both.zip").read_bytes()
    (work / "renamed.zip").write_bytes(optimized.replace(b"ascii.txt", b"other.txt"))
    altered = bytearray(optimized)
    with zipfile.ZipFile(dest / "both.zip") as archive:
        local = archive.getinfo(unicode_name).header_offset
    central = optimized.rindex(unicode_name.encode()) - 46
    altered[local + 7] &= ~8
    altered[central + 9] &= ~8
    (work / "flag.zip").write_bytes(altered)
    altered = bytearray(optimized)
    altered[central + 16] ^= 1
    (work / "crc.zip").write_bytes(altered)
    subprocess.run(["pwsh", "-NoProfile", "-Command", """
        $ErrorActionPreference = 'Stop'
        $source = (Resolve-Path ./out/both.zip).Path
        if (!(./Preprocess-Zip.ps1 $source)) { throw 'Already normalized ZIP rejected' }
        foreach ($file in 'renamed.zip','flag.zip','crc.zip') {
            if ((./Validate-Zip.ps1 $source (Join-Path $PWD $file)) -ne $false) {
                throw "Accepted changed archive $file"
            }
        }
    """], cwd=work, check=True)
    subprocess.run(cmd + ["-InPlace", "-AsciiTempMode:$false"], check=True)
    for name, raw in originals.items():
        if name == "invalid.zip":
            assert (src / name).read_bytes() == raw
        else:
            verify(src / name, raw)
    print("ZIP tests passed")
