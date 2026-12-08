// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// The 3DS test program behind DS3DSCoreTests ("PocketPlay Smoke.3dsx").
// Built by make-smoke.py with Xcode's clang; it needs no 3DS SDK: it talks
// to the system services directly (srv:, gsp::Gpu, hid:USER).
//
// Every frame it draws, in VRAM, shown with GSP SetBufferSwap:
//   top screen, left half:  white if A is held, else red if B, green if X,
//                           blue if Y, dark grey otherwise
//   top screen, right half: red = 128 + circle pad x / 2, green = 128 + y / 2
//   top screen, top 16 rows: grey level = frame counter (low 8 bits)
//   bottom screen: black, with a white 16x16 square where it is touched
//
// No globals, strings or switch tables, so make-smoke.py can lay the code out
// without a linker.

typedef unsigned int u32;
typedef unsigned short u16;
typedef short s16;
typedef unsigned char u8;

#define TOP ((volatile u32 *)0x1F000000)      // 240 x 400, RGBA8, stored rotated
#define BOTTOM ((volatile u32 *)0x1F060000)   // 240 x 320
#define HID_MEM 0x10000000

static inline u32 *commandBuffer(void) {
    u32 tls;
    __asm__ volatile("mrc p15, 0, %0, c13, c0, 3" : "=r"(tls));
    return (u32 *)(tls + 0x80);
}

static inline u32 svcConnectToPort(u32 *handle, const void *name) {
    register u32 r0 __asm__("r0");
    register u32 r1 __asm__("r1") = (u32)name;
    __asm__ volatile("svc 0x2D" : "=r"(r0), "+r"(r1) : : "r2", "r3", "r12", "memory");
    *handle = r1;
    return r0;
}

static inline u32 svcSendSyncRequest(u32 handle) {
    register u32 r0 __asm__("r0") = handle;
    __asm__ volatile("svc 0x32" : "+r"(r0) : : "r1", "r2", "r3", "r12", "memory");
    return r0;
}

static inline void svcSleepThread(u32 nanoseconds) {
    register u32 r0 __asm__("r0") = nanoseconds;
    register u32 r1 __asm__("r1") = 0;
    __asm__ volatile("svc 0x0A" : "+r"(r0), "+r"(r1) : : "r2", "r3", "r12", "memory");
}

static inline u32 svcMapMemoryBlock(u32 handle, u32 address, u32 mine, u32 other) {
    register u32 r0 __asm__("r0") = handle;
    register u32 r1 __asm__("r1") = address;
    register u32 r2 __asm__("r2") = mine;
    register u32 r3 __asm__("r3") = other;
    __asm__ volatile("svc 0x1F" : "+r"(r0), "+r"(r1), "+r"(r2), "+r"(r3) : : "r12", "memory");
    return r0;
}

static u32 getService(u32 srv, u32 name0, u32 name1, u32 length) {
    u32 *cmd = commandBuffer();
    cmd[0] = 0x00050100;   // srv:GetServiceHandle
    cmd[1] = name0;
    cmd[2] = name1;
    cmd[3] = length;
    cmd[4] = 0;
    svcSendSyncRequest(srv);
    return cmd[3];
}

static void swap(u32 gsp, u32 screen, u32 address, u32 stride) {
    u32 *cmd = commandBuffer();
    cmd[0] = 0x00050200;   // GSPGPU:SetBufferSwap
    cmd[1] = screen;
    cmd[2] = 0;            // first buffer
    cmd[3] = address;
    cmd[4] = address;
    cmd[5] = stride;
    cmd[6] = 0;            // RGBA8
    cmd[7] = 0;
    cmd[8] = 0;
    svcSendSyncRequest(gsp);
}

static u32 rgba(u32 r, u32 g, u32 b) { return (r << 24) | (g << 16) | (b << 8) | 0xFF; }

void _start(void) {
    volatile u32 port[2];
    port[0] = 0x3A767273;   // "srv:"
    port[1] = 0;
    u32 srv = 0;
    svcConnectToPort(&srv, (const void *)port);
    u32 gsp = getService(srv, 0x3A707367, 0x7570473A, 8);   // "gsp::Gpu"
    u32 hid = getService(srv, 0x3A646968, 0x52455355, 8);   // "hid:USER"

    u32 *cmd = commandBuffer();
    cmd[0] = 0x00160042;   // GSPGPU:AcquireRight
    cmd[1] = 0;
    cmd[2] = 0;
    cmd[3] = 0xFFFF8001;   // this process
    svcSendSyncRequest(gsp);

    cmd[0] = 0x000A0000;   // HID:GetIPCHandles
    svcSendSyncRequest(hid);
    svcMapMemoryBlock(cmd[3], HID_MEM, 1, 0x10000000);   // read-only, "don't care" for others

    u32 frame = 0;
    for (;;) {
        const u8 *h = (const u8 *)HID_MEM;
        const u32 keys = *(const volatile u32 *)(h + 0x1C);
        const u32 padIndex = *(const volatile u32 *)(h + 0x10) & 7;
        const s16 cx = *(const volatile s16 *)(h + 0x28 + padIndex * 0x10 + 0xC);
        const s16 cy = *(const volatile s16 *)(h + 0x28 + padIndex * 0x10 + 0xE);
        const u32 touchIndex = *(const volatile u32 *)(h + 0xB8) & 7;
        const u16 tx = *(const volatile u16 *)(h + 0xC8 + touchIndex * 8);
        const u16 ty = *(const volatile u16 *)(h + 0xC8 + touchIndex * 8 + 2);
        const u32 touched = *(const volatile u32 *)(h + 0xC8 + touchIndex * 8 + 4) & 0x7F;

        u32 left = rgba(0x20, 0x20, 0x20);
        if (keys & (1 << 0)) left = rgba(0xFF, 0xFF, 0xFF);
        else if (keys & (1 << 1)) left = rgba(0xFF, 0, 0);
        else if (keys & (1 << 10)) left = rgba(0, 0xFF, 0);
        else if (keys & (1 << 11)) left = rgba(0, 0, 0xFF);
        int sx = 128 + cx / 2, sy = 128 + cy / 2;
        sx = sx < 0 ? 0 : sx > 255 ? 255 : sx;
        sy = sy < 0 ? 0 : sy > 255 ? 255 : sy;
        const u32 right = rgba((u32)sx, (u32)sy, 0);
        const u32 level = frame & 0xFF;
        const u32 counter = rgba(level, level, level);

        // The top screen is stored a column at a time: x picks the column,
        // and y counts up from the screen's bottom edge.
        for (u32 x = 0; x < 400; x++) {
            volatile u32 *column = TOP + x * 240;
            const u32 colour = x < 200 ? left : right;
            for (u32 y = 0; y < 224; y++) column[y] = colour;
            for (u32 y = 224; y < 240; y++) column[y] = counter;
        }
        for (u32 x = 0; x < 320; x++) {
            volatile u32 *column = BOTTOM + x * 240;
            const int near = touched && x + 8 >= tx && x < tx + 8u;
            for (u32 y = 0; y < 240; y++) {
                const u32 row = 239 - y;   // from the top
                column[y] = near && row + 8 >= ty && row < ty + 8u ? rgba(0xFF, 0xFF, 0xFF) : rgba(0, 0, 0);
            }
        }
        swap(gsp, 0, 0x1F000000, 240 * 4);
        swap(gsp, 1, 0x1F060000, 240 * 4);
        frame++;
        svcSleepThread(16000000);
    }
}
