"""Makes the ARM64 Image that QEMU and the Virtualization framework load out of an
ELF file. The Image header takes the place of the ELF header; the program headers
stay, because the kernel reads its own access rights there."""
import struct, sys
elf = open(sys.argv[1], 'rb').read()
phoff, = struct.unpack_from('<Q', elf, 32)
phnum, = struct.unpack_from('<H', elf, 56)
assert phoff == 64
loads = [p for p in (struct.unpack_from('<IIQQQQQQ', elf, 64 + 56 * i) for i in range(phnum)) if p[0] == 1]
base = loads[0][3]
assert base == 0x400000
end = max(p[3] + p[6] for p in loads)
flat = bytearray(max(p[3] + p[5] for p in loads) - base)
for p in loads:
    flat[p[3] - base:p[3] - base + p[5]] = elf[p[2]:p[2] + p[5]]
note = flat.find(struct.pack('<III', 7, 8, 1) + b'misihi\0\0')
assert note > 0, 'the kernel is not in the file'
entry = struct.unpack_from('<Q', flat, note + 20)[0] - base
flat[0:64] = struct.pack('<IIQQQQQQII', 0x14000000 | entry >> 2, 0, 0x200000, end - base, 0xA,
                         phnum, 0, 0, 0x644d5241, 0)
open(sys.argv[2], 'wb').write(flat)
