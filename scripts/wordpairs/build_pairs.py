#!/usr/bin/env python3
"""Turns word-pair counts ("first second count" lines) into the keyboard's binary table:
UInt32 count, then that many UInt64 keys (FNV-1a of "first second", sorted), then Float32
P(second | first). Little-endian. Usage: build_pairs.py pt_bigrams.txt out.bin"""
import struct, sys, collections

def fnv(s: bytes) -> int:
    h = 0xcbf29ce484222325
    for b in s:
        h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return h

rows, totals = [], collections.Counter()
for line in open(sys.argv[1], encoding='utf8'):
    f = line.split()
    if len(f) != 3: continue
    rows.append((f[0], f[1], int(f[2])))
    totals[f[0]] += int(f[2])
entries = sorted((fnv(f"{a} {b}".encode()), c / totals[a]) for a, b, c in rows)
with open(sys.argv[2], 'wb') as out:
    out.write(struct.pack('<I', len(entries)))
    out.write(struct.pack(f'<{len(entries)}Q', *[k for k, _ in entries]))
    out.write(struct.pack(f'<{len(entries)}f', *[p for _, p in entries]))
print(len(entries), "pairs")
