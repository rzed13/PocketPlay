@ PocketPlay
@ Copyright (C) 2026 rzed13
@ SPDX-License-Identifier: GPL-3.0-or-later
@ The GBA test tone (make-music.py). Assemble: xcrun clang -target armv4t-none-eabi -c tone.s

    .arm
    .text
start:
    mov r0, #0x04000000
    mov r2, #0x80
    strh r2, [r0, #0x84]      @ SOUNDCNT_X: sound on
    ldr r2, =0x1177
    strh r2, [r0, #0x80]      @ SOUNDCNT_L: full volume, channel 1 left and right
    mov r2, #2
    strh r2, [r0, #0x82]      @ SOUNDCNT_H: tone channels at 100%
    mov r2, #0
    strh r2, [r0, #0x60]      @ SOUND1CNT_L: no sweep
    ldr r2, =0xF080
    strh r2, [r0, #0x62]      @ SOUND1CNT_H: volume 15, 50% duty
    ldr r1, =0x08000200
    ldrh r2, [r1]             @ the pitch, set by each track's minigsf
    orr r2, r2, #0x8000
    strh r2, [r0, #0x64]      @ SOUND1CNT_X: start
loop:
    b loop
    .pool
