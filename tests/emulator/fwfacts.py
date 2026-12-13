#!/usr/bin/env python3
"""fwfacts.py - what a firmware's kernel says, read from the imported firmware.

Run with python3 -I. The same file is in kindle-tailscale and kindle-devkit
(tests/emulator/fwfacts.py); change both.

  fwfacts.py FIRMWARE_DIR [KMOD_DIR]   print the facts and the expectation as JSON

FIRMWARE_DIR is a folder the emulator imported an update package into
(eink-emulator/firmware/versions/<model>/<version>/: boot.img or uImage,
rootfs.img). The firmware is Amazon's, checked by SHA-256 when it was
pinned; it is still parsed as untrusted input (size limits, no execution).

Facts: release and banner of the kernel (/proc/version), CONFIG_TUN from the
embedded configuration (IKCONFIG). With KMOD_DIR (package/kmod/ of
kindle-tailscale) also which bundled tun.ko would load, by the rules of
package/lib.sh (load_tun_module, ko_fits):
  bundled     a bundled module's proc_version is exactly /proc/version
  compatible  a bundled module has the vermagic of the system's modules and
              the same CRC for every symbol both import (module_layout too)
  no_match    neither
The expectation columns of firmware.tsv follow from them:
  kernel  ok (>= 3.2, Go's minimum) or old
  tun     builtin (CONFIG_TUN=y), bundled, compatible, no_match; "-" for an
          old kernel; system_module for CONFIG_TUN=m
Needs lzop for LZO kernels (all Kindles so far) and debugfs (e2fsprogs) for
the modules in rootfs.img.
"""

import gzip
import json
import lzma
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

LZO_MAGIC = b"\x89LZO\x00\r\n\x1a\n"
BANNER = re.compile(rb"Linux version (\S+) \([^\x00\n]*\) #[^\x00\n]*\n")
MAX_IMAGE = 64 << 20
MAX_KERNEL = 128 << 20
MAX_MODULE = 4 << 20


def kernel_streams(d):
    """Every compressed stream in a boot image that unpacks to a kernel."""
    if d[:4] == b"\x27\x05\x19\x56":  # U-Boot uImage header
        d = d[64:]
    for magic, unpack in ((b"\x1f\x8b\x08", lambda x: zlib.decompressobj(31).decompress(x, MAX_KERNEL)),
                          (b"\xfd7zXZ\x00", lambda x: lzma.LZMADecompressor().decompress(x, MAX_KERNEL))):
        i = d.find(magic)
        while i >= 0:
            try:
                yield unpack(d[i:])
            except (zlib.error, lzma.LZMAError):
                pass
            i = d.find(magic, i + 1)
    i = d.find(LZO_MAGIC)
    while i >= 0 and shutil.which("lzop"):
        # lzop ends with an error after the stream (the rest of the zImage
        # follows); the data is checked by the caller.
        p = subprocess.run(["lzop", "-dc"], input=d[i:], capture_output=True, check=False, timeout=120)
        yield p.stdout[:MAX_KERNEL]
        i = d.find(LZO_MAGIC, i + 1)


def kernel_facts(fw_dir):
    """{release, proc_version, config_tun (y, m, n or "")} of the kernel in
    fw_dir, or {} if no kernel with a banner was found."""
    for name in ("boot.img", "uImage", "zImage"):
        img = Path(fw_dir) / name
        if img.is_file() and img.stat().st_size <= MAX_IMAGE:
            break
    else:
        return {}
    for k in kernel_streams(img.read_bytes()):
        m = BANNER.search(k)
        if not m:
            continue
        facts = {"release": m.group(1).decode(errors="replace"), "proc_version": m.group(0).decode(errors="replace"),
                 "config_tun": ""}
        i = k.find(b"IKCFG_ST")
        j = k.find(b"IKCFG_ED", i + 8) if i >= 0 else -1
        if i >= 0 and j > i:
            try:
                cfg = gzip.decompress(k[i + 8:j])
                t = re.search(rb"^CONFIG_TUN=([ym])$", cfg, re.M)
                facts["config_tun"] = t.group(1).decode() if t else "n"
            except (OSError, EOFError, zlib.error):
                pass
        return facts
    return {}


def kernel_level(release):
    """ok if the release is at least 3.2 (Go's minimum), old if below."""
    m = re.match(r"(\d+)\.(\d+)", release or "")
    if not m:
        return ""
    return "ok" if (int(m.group(1)), int(m.group(2))) >= (3, 2) else "old"


# ---------------------------------------------------------------- modules

def elf_sections(d):
    """{name: bytes} of a 32-bit little-endian ELF file, {} if it is none."""
    if len(d) < 52 or d[:7] != b"\x7fELF\x01\x01\x01":
        return {}
    shoff, = struct.unpack_from("<I", d, 0x20)
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", d, 0x2E)
    if shentsize < 40 or not 0 < shnum < 1000 or shstrndx >= shnum or shoff + shnum * shentsize > len(d):
        return {}
    secs = [struct.unpack_from("<10I", d, shoff + n * shentsize) for n in range(shnum)]
    stro = secs[shstrndx][4]
    out = {}
    for s in secs:
        end = d.find(b"\0", stro + s[0])
        name = d[stro + s[0]:end].decode(errors="replace")
        if s[1] != 8:  # SHT_NOBITS has no data in the file
            out[name] = d[s[4]:s[4] + s[5]]
    return out


def vermagic(d):
    m = re.search(rb"vermagic=([^\0]*)", elf_sections(d).get(".modinfo", b""))
    return m.group(1).decode(errors="replace").strip() if m else ""


def versions(d):
    """{symbol: crc} of the __versions section (what the module imports)."""
    v = elf_sections(d).get("__versions", b"")
    out = {}
    for o in range(0, len(v) - 63, 64):
        crc, = struct.unpack_from("<I", v, o)
        name = v[o + 4:o + 64].split(b"\0", 1)[0].decode(errors="replace")
        if re.fullmatch(r"[A-Za-z0-9_.]+", name):
            out[name] = crc
    return out


def system_modules(rootfs, release, dest):
    """Copy /lib/modules/<release> out of rootfs.img with debugfs. Returns
    the .ko files, or [] if there are none."""
    if not shutil.which("debugfs") or not re.fullmatch(r"[A-Za-z0-9._+-]+", release):
        return []
    subprocess.run(["debugfs", "-R", f"rdump /lib/modules/{release} {dest}", str(rootfs)],
                   capture_output=True, check=False, timeout=300)
    return sorted((p for p in Path(dest).rglob("*.ko") if p.is_file() and not p.is_symlink()),
                  key=lambda p: (p.stat().st_size, str(p)))


def kernel_modinfo(fw_dir, release):
    """What lib.sh's kernel_modinfo finds on the device: the vermagic of
    the smallest module and the CRCs of the 40 smallest (a symbol with two
    different CRCs left out)."""
    with tempfile.TemporaryDirectory() as tmp:
        kos = [p for p in system_modules(Path(fw_dir) / "rootfs.img", release, tmp) if p.stat().st_size <= MAX_MODULE][:40]
        magic, seen = "", {}
        for p in kos:
            d = p.read_bytes()
            magic = magic or vermagic(d)
            for name, crc in versions(d).items():
                seen.setdefault(name, set()).add(crc)
        return magic, {n: c.pop() for n, c in seen.items() if len(c) == 1}, len(kos)


def ko_fits(ko, magic, crcs, release):
    """lib.sh ko_fits: ok, vermagic or crc."""
    have = vermagic(ko)
    if magic:
        if have != magic:
            return "vermagic"
    elif have.split(" ")[0] != release:
        return "vermagic"
    if not crcs:
        return "ok"
    mine = versions(ko)
    common = set(mine) & set(crcs)
    return "ok" if "module_layout" in common and all(mine[n] == crcs[n] for n in common) else "crc"


def bundled_match(fw_dir, facts, kmod_dir):
    """bundled, compatible or no_match, and a note on how."""
    dirs = sorted(p for p in Path(kmod_dir).iterdir() if (p / "tun.ko").is_file() and (p / "proc_version").is_file())
    for p in dirs:
        if (p / "proc_version").read_text(errors="replace").strip() == facts["proc_version"].strip():
            return "bundled", f"kmod/{p.name}/proc_version is /proc/version"
    if not dirs:
        return "no_match", "no bundled module"
    magic, crcs, n = kernel_modinfo(fw_dir, facts["release"])
    for p in dirs:
        fit = ko_fits((p / "tun.ko").read_bytes(), magic, crcs, facts["release"])
        if fit == "ok":
            return "compatible", f"kmod/{p.name}/tun.ko fits {n} system modules (vermagic, {len(crcs)} CRCs)"
    return "no_match", f"no bundled tun.ko fits ({n} system modules compared)"


def expectation(fw_dir, kmod_dir=None):
    """Facts and the expected columns kernel and tun of firmware.tsv."""
    facts = kernel_facts(fw_dir)
    if not facts:
        return {"error": f"no kernel found in {fw_dir}"}
    level = kernel_level(facts["release"])
    out = dict(facts, kernel=level)
    if level == "old":
        out.update(tun="-", how="kernel below 3.2")
    elif facts["config_tun"] == "y":
        out.update(tun="builtin", how="CONFIG_TUN=y")
    elif facts["config_tun"] == "m":
        out.update(tun="system_module", how="CONFIG_TUN=m")
    elif facts["config_tun"] == "":
        out.update(tun="", how="no embedded configuration: CONFIG_TUN unknown")
    elif kmod_dir and Path(kmod_dir).is_dir():
        out["tun"], out["how"] = bundled_match(fw_dir, facts, kmod_dir)
    else:
        out.update(tun="no_match", how="CONFIG_TUN not set, no bundled modules in this repository")
    return out


def main(argv):
    if len(argv) not in (2, 3):
        print(__doc__, file=sys.stderr)
        return 2
    json.dump(expectation(argv[1], argv[2] if len(argv) == 3 else None), sys.stdout, indent=1)
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
