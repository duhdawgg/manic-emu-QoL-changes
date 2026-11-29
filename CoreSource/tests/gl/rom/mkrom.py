# Packs ARM9/ARM7 binaries into a minimal homebrew .nds image (GBATEK header layout).
import struct, sys
def crc16(data):
    crc = 0xFFFF
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = (crc >> 1) ^ 0xA001 if crc & 1 else crc >> 1
    return crc
arm9 = open(sys.argv[1],'rb').read(); arm7 = open(sys.argv[2],'rb').read(); title = sys.argv[4].encode()[:12]
pad = lambda b: b + b'\0' * (-len(b) % 0x200)
arm9, arm7 = pad(arm9), pad(arm7)
h = bytearray(0x200)
h[0:12] = title.ljust(12, b'\0'); h[12:16] = b'####'; h[16:18] = b'00'
h[0x14] = 0  # capacity 128 KB
off9, off7 = 0x200, 0x200 + len(arm9)
struct.pack_into('<IIII', h, 0x20, off9, 0x02000000, 0x02000000, len(arm9))
struct.pack_into('<IIII', h, 0x30, off7, 0x037F8000, 0x037F8000, len(arm7))
struct.pack_into('<I', h, 0x80, off7 + len(arm7))
struct.pack_into('<I', h, 0x84, 0x200)
struct.pack_into('<H', h, 0x15E, crc16(h[:0x15E]))
img = bytes(h) + arm9 + arm7
img += b'\0' * (0x10000 - len(img))  # melonDS wants at least a full header area
open(sys.argv[3],'wb').write(img)
