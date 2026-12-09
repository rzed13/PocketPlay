#!/usr/bin/env python3
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Makes the soundtrack player's test files, from programs of our own:
#   Test Tones.gbs: a Game Boy sound file, track 1 a 128 Hz tone, track 2 256 Hz.
#   Test Tones/: a GBA rip, tones.gsflib (the player) and two .minigsf tracks
#   that each set the pitch (256 Hz and 512 Hz), with tags.
import os, struct, zlib

here = os.path.dirname(os.path.abspath(__file__))

# Game Boy: init saves the track (A), turns the sound on, and starts channel 1
# at frequency 0x400 (128 Hz) for track 0 or 0x600 (256 Hz) for track 1. play: ret.
init = bytes([0x47, 0x3E, 0x80, 0xE0, 0x26, 0x3E, 0x77, 0xE0, 0x24, 0x3E, 0x11, 0xE0, 0x25,
              0x3E, 0x80, 0xE0, 0x11, 0x3E, 0xF0, 0xE0, 0x12, 0x3E, 0x00, 0xE0, 0x13,
              0x78, 0x87, 0xF6, 0x84, 0xE0, 0x14, 0xC9])
code = init.ljust(0x20, b"\x00") + bytes([0xC9])
def text(s): return s.encode().ljust(32, b"\x00")
gbs = b"GBS\x01" + bytes([2, 1]) + struct.pack("<HHHH", 0x400, 0x400, 0x420, 0xFFFE) + bytes([0, 0])
gbs += text("Test Tones") + text("PocketPlay") + text("2026 rzed13") + code
open(os.path.join(here, "Test Tones.gbs"), "wb").write(gbs)

# GBA (ARM, assembled from tone.s beside this): sound on, channel 1
# at the pitch read from 0x08000200, then loop.
arm = bytes.fromhex("0103a0e38020a0e3b428c0e12c209fe5b028c0e10220a0e3b228c0e10020a0e3b026c0e118209fe5b226c0e114109fe5b020d1e1022982e3b426c0e1feffffea7711000080f0000000020008")
rom = bytearray(0x204)
rom[0:4] = struct.pack("<I", 0xEA00002E)   # b 0xC0
rom[0xB2] = 0x96
rom[0xC0:0xC0 + len(arm)] = arm

def psf(program, tags):
    packed = zlib.compress(program)
    data = b"PSF\x22" + struct.pack("<III", 0, len(packed), zlib.crc32(packed)) + packed
    return data + b"[TAG]" + "".join(f"{k}={v}\n" for k, v in tags.items()).encode()

def gsf(offset, data):
    return struct.pack("<III", 0x08000000, 0x08000000 + offset, len(data)) + bytes(data)

folder = os.path.join(here, "Test Tones")
os.makedirs(folder, exist_ok=True)
open(os.path.join(folder, "tones.gsflib"), "wb").write(psf(gsf(0, rom), {}))
for name, pitch, title in [("01 Low.minigsf", 0x600, "Low"), ("02 High.minigsf", 0x700, "High")]:
    tags = {"_lib": "tones.gsflib", "title": title, "artist": "PocketPlay", "game": "Test Tones",
            "length": "0:05", "fade": "1"}
    open(os.path.join(folder, name), "wb").write(psf(gsf(0x200, struct.pack("<H", pitch)), tags))
