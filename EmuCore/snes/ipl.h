// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// PocketPlay's own boot program for the SNES sound CPU (SPC700), used in
// place of the console's 64-byte IPL ROM, which PocketPlay doesn't ship.
//
// Written for PocketPlay from the publicly documented upload protocol that
// games use to send their sound driver to the sound CPU:
//   1. The sound CPU clears zero page, sets its stack and shows $AA,$BB on
//      ports 0 and 1, then waits for the main CPU to write $CC to port 0.
//   2. A command: ports 2-3 hold an address, port 1 says what to do
//      (0 = start running at that address, anything else = receive a block
//      there), port 0 holds the command's "kick" value, which is echoed.
//   3. A block: for each byte the main CPU puts the data on port 1 and the
//      byte's index (0, 1, 2 ...) on port 0; the byte is stored and the index
//      echoed. A port 0 value ahead of the next index is the next command.
// It runs from $FFC0, and the last two bytes are the reset vector.
//
//   FFC0  E8 00     mov a,#$00
//   FFC2  CD F0     mov x,#$F0
//   FFC4  1D        dec x            ; clear $EF down to $00
//   FFC5  C6        mov (x),a
//   FFC6  D0 FC     bne $FFC4
//   FFC8  CD EF     mov x,#$EF
//   FFCA  BD        mov sp,x
//   FFCB  8F AA F4  mov $F4,#$AA     ; ready: $AA,$BB on ports 0-1
//   FFCE  8F BB F5  mov $F5,#$BB
//   FFD1  E8 CC     mov a,#$CC
//   FFD3  2E F4 FD  cbne $F4,$FFD3   ; wait for $CC
//   FFD6  BA F6     movw ya,$F6      ; command: address from ports 2-3
//   FFD8  DA 00     movw $00,ya
//   FFDA  BA F4     movw ya,$F4      ; a = kick, y = what to do
//   FFDC  C4 F4     mov $F4,a        ; echo the kick
//   FFDE  DD        mov a,y
//   FFDF  F0 17     beq $FFF8        ; 0: start the program
//   FFE1  EB F4     mov y,$F4        ; block: wait for index 0
//   FFE3  D0 FC     bne $FFE1
//   FFE5  E4 F5     mov a,$F5        ; a byte: read it, echo its index, store it
//   FFE7  CB F4     mov $F4,y
//   FFE9  D7 00     mov [$00]+y,a
//   FFEB  FC        inc y
//   FFEC  D0 02     bne $FFF0
//   FFEE  AB 01     inc $01          ; next 256-byte page
//   FFF0  7E F4     cmp y,$F4        ; wait for the next index ...
//   FFF2  F0 F1     beq $FFE5
//   FFF4  10 FA     bpl $FFF0        ; (port 0 still shows the last one)
//   FFF6  2F DE     bra $FFD6        ; ... or a new command
//   FFF8  CD 00     mov x,#$00
//   FFFA  1F 00 00  jmp [$0000+x]
//   FFFD  00        nop
//   FFFE  C0 FF     reset vector: $FFC0

#ifndef POCKETPLAY_SNES_IPL_H
#define POCKETPLAY_SNES_IPL_H

static const unsigned char pocketplay_snes_ipl[64] = {
    0xE8, 0x00, 0xCD, 0xF0, 0x1D, 0xC6, 0xD0, 0xFC, 0xCD, 0xEF, 0xBD, 0x8F, 0xAA, 0xF4, 0x8F, 0xBB,
    0xF5, 0xE8, 0xCC, 0x2E, 0xF4, 0xFD, 0xBA, 0xF6, 0xDA, 0x00, 0xBA, 0xF4, 0xC4, 0xF4, 0xDD, 0xF0,
    0x17, 0xEB, 0xF4, 0xD0, 0xFC, 0xE4, 0xF5, 0xCB, 0xF4, 0xD7, 0x00, 0xFC, 0xD0, 0x02, 0xAB, 0x01,
    0x7E, 0xF4, 0xF0, 0xF1, 0x10, 0xFA, 0x2F, 0xDE, 0xCD, 0x00, 0x1F, 0x00, 0x00, 0x00, 0xC0, 0xFF,
};

#endif
