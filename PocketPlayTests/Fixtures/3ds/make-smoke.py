#!/usr/bin/env python3
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds "PocketPlay Smoke.3dsx" from smoke.c with Xcode's clang (no 3DS SDK):
# compiles for the 3DS's ARM11, lays .text out at 0x00100000 (where 3DSX code
# loads), resolves its few branch relocations and writes a 3DSX with no
# relocation tables.
import os, struct, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__))
obj = os.path.join(here, 'smoke.o')
subprocess.run(['xcrun', 'clang', '--target=armv6k-none-eabi', '-marm', '-mfloat-abi=soft', '-O2',
                '-fno-pic', '-ffreestanding', '-nostdlib', '-fno-builtin', '-fno-jump-tables',
                '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '-c',
                os.path.join(here, 'smoke.c'), '-o', obj], check=True)
data = open(obj, 'rb').read()
os.remove(obj)
shoff, = struct.unpack_from('<I', data, 0x20)
shentsize, shnum, shstrndx = struct.unpack_from('<HHH', data, 0x2E)
secs = [struct.unpack_from('<IIIIIIIIII', data, shoff + i * shentsize) for i in range(shnum)]
def name(offset, table):
    start = secs[table][4] + offset
    return data[start:data.index(b'\0', start)].decode()
by_name = {name(s[0], shstrndx): i for i, s in enumerate(secs)}
for section in by_name:
    if section.startswith(('.rodata', '.data', '.bss')) and secs[by_name[section]][5]:
        sys.exit(f'smoke.c must not need {section}')
text_index = by_name['.text']
text = bytearray(data[secs[text_index][4]:secs[text_index][4] + secs[text_index][5]])
symtab = secs[by_name['.symtab']]
strtab = symtab[6]
syms = [struct.unpack_from('<IIIBBH', data, symtab[4] + i * 16) for i in range(symtab[5] // 16)]
entry = [s[1] for s in syms if name(s[0], strtab) == '_start'][0]
# 3DSX starts at the first byte of code: if _start isn't there, a branch to it goes first.
prefix = 4 if entry else 0
BASE = 0x00100000 + prefix
if '.rel.text' in by_name:
    rel = secs[by_name['.rel.text']]
    for k in range(rel[5] // 8):
        offset, info = struct.unpack_from('<II', data, rel[4] + k * 8)
        kind, index = info & 0xFF, info >> 8
        sym = syms[index]
        if sym[5] != text_index:
            sys.exit(f'unresolved symbol {name(sym[0], strtab)}')
        target, place = BASE + sym[1], BASE + offset
        word, = struct.unpack_from('<I', text, offset)
        if kind in (28, 29):   # R_ARM_CALL, R_ARM_JUMP24
            addend = (word & 0xFFFFFF) << 2
            if addend & (1 << 25): addend -= 1 << 26
            word = (word & 0xFF000000) | (((target + addend - place) >> 2) & 0xFFFFFF)
        elif kind == 2:        # R_ARM_ABS32
            word = (target + word) & 0xFFFFFFFF
        else:
            sys.exit(f'unhandled relocation {kind}')
        struct.pack_into('<I', text, offset, word)
if prefix:
    text = bytearray(struct.pack('<I', 0xEA000000 | (((entry + prefix - 8) >> 2) & 0xFFFFFF))) + text
while len(text) % 4: text += b'\0'
bss = 0x1000
header = struct.pack('<4sHHIIIIII', b'3DSX', 32, 8, 0, 0, len(text), 0, bss, bss)
relocs = b'\0' * (3 * 8)
out = os.path.join(here, 'PocketPlay Smoke.3dsx')
open(out, 'wb').write(header + relocs + text)
print(f'{out}: {len(text)} bytes of code')
