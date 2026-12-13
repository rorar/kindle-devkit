"""sigframe.py CORE: find the ARM signal frame(s) on the stacks of a 32-bit ARM core and print the
interrupted context (pc, lr, sp, fault address) - the place where the signal hit, which Xorg's own
handler hides behind abort(). No debug symbols needed.

Used by "kdev crash pull" for the cores of the crash capture (setting crash_capture). Written during
the investigation of the X crash of 2026-12-13 and tested in the emulator with the X server of
firmware 5.18.1."""
import struct, sys
d = open(sys.argv[1], "rb").read()
assert d[:4] == b"\x7fELF" and d[4] == 1
phoff, = struct.unpack_from("<I", d, 28); phentsize, phnum = struct.unpack_from("<HH", d, 42)
loads, files, sp_regs = [], [], []
for i in range(phnum):
    p_type, off, vaddr, paddr, filesz, memsz, flags, align = struct.unpack_from("<8I", d, phoff + i * phentsize)
    if p_type == 1: loads.append((vaddr, off, filesz, memsz, flags))
    if p_type == 4:
        pos, end = off, off + filesz
        while pos < end:
            namesz, descsz, ntype = struct.unpack_from("<3I", d, pos); pos += 12
            name = d[pos:pos + namesz].rstrip(b"\0"); pos += (namesz + 3) & ~3
            desc = d[pos:pos + descsz]; pos += (descsz + 3) & ~3
            if name == b"CORE" and ntype == 1:      # NT_PRSTATUS: pr_reg at offset 72, 18 words
                regs = struct.unpack_from("<18I", desc, 72); pid, = struct.unpack_from("<I", desc, 24)
                sp_regs.append((pid, regs))
            if name == b"CORE" and ntype == 0x46494c45:  # NT_FILE
                count, pagesz = struct.unpack_from("<2I", desc, 0)
                ents = [struct.unpack_from("<3I", desc, 8 + 12 * k) for k in range(count)]
                names = desc[8 + 12 * count:].split(b"\0")
                files = [(s, e, names[k].decode()) for k, (s, e, o) in enumerate(ents)]
def where(a):
    for s, e, n in files:
        if s <= a < e: return "%s+0x%x" % (n, a - s)
    return "?"
def execu(a):
    return any(v <= a < v + m and f & 1 for v, o, fs, m, f in loads)
for pid, regs in sp_regs:
    print("thread %d: pc=%#x (%s) lr=%#x sp=%#x" % (pid, regs[15], where(regs[15]), regs[14], regs[13]))
for vaddr, off, filesz, memsz, flags in loads:
    if not any(vaddr <= r[13] < vaddr + memsz for _, r in sp_regs): continue   # stacks only
    words = struct.unpack_from("<%dI" % (filesz // 4), d, off)
    for i in range(len(words) - 21):
        # struct sigcontext: trap_no, error_code, oldmask, r0..r10, fp, ip, sp, lr, pc, cpsr, fault_address
        sp, lr, pc, cpsr, fault = words[i + 16:i + 21]
        if cpsr & 0x1f == 0x10 and cpsr & 0x0e00ffc0 == 0 and vaddr <= sp < vaddr + memsz and sp > vaddr + 4 * i and words[i] < 64 and words[i + 2] < 0x100000:
            if where(pc) != '?' or execu(pc):
                print("signal frame at %#x: trap_no=%d error_code=%#x pc=%#x (%s) lr=%#x (%s) sp=%#x cpsr=%#x fault_address=%#x" % (
                    vaddr + 4 * i, words[i], words[i + 1], pc, where(pc), lr, where(lr & ~1), sp, cpsr, fault))
