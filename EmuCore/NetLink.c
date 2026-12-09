// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later
//
// A link cable to another phone (or, for Game Boy games, to another game on
// this one): an mGBA serial-port driver of PocketPlay's own, for the Game Boy
// Advance and for the Game Boy and Game Boy Color. How it keeps the two games
// together is in EmuNetLink.h.

#include "EmuNetLink.h"

#include <mgba/core/core.h>
#include <mgba/core/timing.h>
#include <mgba/internal/gb/gb.h>
#include <mgba/internal/gb/io.h>
#include <mgba/internal/gb/sio.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/io.h>
#include <mgba/internal/gba/sio.h>
#include <stdlib.h>
#include <string.h>

struct mCore *emu_mgba_core(EmuCore *emu);

enum { MAX_TRANSFERS = 64, RING = 64, QUEUE = 1024 };
enum Kind { KIND_MULTI = 1, KIND_NORMAL8 = 2, KIND_NORMAL32 = 3, KIND_GB = 4 };

struct Transfer {
    uint32_t offset;   // cycles into the frame
    uint8_t kind;
    uint8_t baud;      // multiplayer only
    uint32_t word;
};

struct Packet {
    uint32_t frame;
    uint16_t siocnt;
    uint16_t multiSend;
    uint32_t data32;
    uint8_t nInit, nResp;
    struct Transfer init[MAX_TRANSFERS];
    uint32_t resp[MAX_TRANSFERS];
};

struct EmuNetLink {
    struct GBASIODriver d;   // first, so the GBA driver is the link
    struct GBSIODriver gbd;
    EmuCore *emu;
    struct GBA *gba;         // one of these two
    struct GB *gb;
    int id;
    uint32_t delay;
    uint32_t frame;
    uint32_t frameStart;   // mTiming's own clock (it wraps; differences don't care)

    struct Packet out;            // this side's packet for the running frame
    struct Packet peer[RING];
    bool have[RING];
    const struct Packet *cur;     // the other side's packet for frame - delay
    int ownIndex;
    // The other side's transfers still to replay here: last frame's leftovers
    // (a frame can end before its last one comes round), then this frame's.
    struct Transfer replays[2 * MAX_TRANSFERS];
    int nReplays, replayIndex;
    int32_t replayWaited;   // cycles the next replay has waited for this game to be ready

    // The other side as last heard.
    uint16_t peerSiocnt, peerMulti;
    uint32_t peer32;

    struct mTimingEvent ownEvent, replayEvent, replayDoneEvent;
    uint8_t ownKind;
    uint32_t ownResponse;
    uint8_t replayKind;
    uint32_t replayWord, replayResponse;

    // Answers in a stream (everything but GBA multiplayer, whose answers go
    // frame by frame): every word the other side sent, once and in order.
    uint32_t queue[QUEUE];
    unsigned queueHead, queueCount;

    uint32_t started, replayed;
};

static EmuNetLink *linkOfGB(struct GBSIODriver *driver) {
    return (EmuNetLink *) ((char *) driver - offsetof(EmuNetLink, gbd));
}

static uint16_t *io(EmuNetLink *link) { return link->gba->memory.io; }
static struct mTiming *timing(EmuNetLink *link) { return link->gb ? &link->gb->timing : &link->gba->timing; }

static int32_t normalCycles(uint16_t siocnt) {
    int32_t cycles = (siocnt & 2) ? 8 * 8 : 64 * 8;
    if (siocnt & 0x1000) cycles *= 4;
    return cycles;
}

static void raiseIRQ(EmuNetLink *link, uint32_t late) { GBARaiseIRQ(link->gba, GBA_IRQ_SIO, late); }

/// The other side's answer to this side's next transfer.
static uint32_t nextResponse(EmuNetLink *link, enum Kind kind) {
    if (kind == KIND_MULTI) {
        // GBA multiplayer games send a block each frame: answers keep to frames.
        int i = link->ownIndex++;
        if (link->cur && i < link->cur->nResp) return link->cur->resp[i];
    } else if (link->queueCount) {
        uint32_t word = link->queue[link->queueHead];
        link->queueHead = (link->queueHead + 1) % QUEUE;
        link->queueCount--;
        return word;
    }
    // Nothing yet (the first frames): what the other side has out now.
    if (kind == KIND_MULTI) return link->peerMulti;
    if (kind == KIND_NORMAL8 || kind == KIND_GB) return link->peerMulti & 0xFF;
    return link->peer32;
}

static void enqueueAnswers(EmuNetLink *link, const struct Packet *x) {
    for (int i = 0; i < x->nResp; i++) {
        // The answer to a transfer the other side didn't take is no word at all.
        if (x->resp[i] == 0xFFFFFFFF && link->gb == NULL) continue;
        if (link->queueCount == QUEUE) {   // far behind: drop the oldest
            link->queueHead = (link->queueHead + 1) % QUEUE;
            link->queueCount--;
        }
        link->queue[(link->queueHead + link->queueCount) % QUEUE] = x->resp[i];
        link->queueCount++;
    }
}

static void record(EmuNetLink *link, uint8_t kind, uint8_t baud, uint32_t word) {
    if (link->out.nInit >= MAX_TRANSFERS) return;
    uint32_t now = (uint32_t) mTimingCurrentTime(timing(link));
    link->out.init[link->out.nInit++] = (struct Transfer) {
        .offset = now - link->frameStart, .kind = kind, .baud = baud, .word = word };
    link->started++;
}

// This side's own transfer finishing.
static void ownDone(struct mTiming *t, void *context, uint32_t late) {
    (void) t;
    EmuNetLink *link = context;
    struct GBASIO *sio = link->d.p;
    uint16_t *r = io(link);
    switch (link->ownKind) {
    case KIND_MULTI:
        r[REG_SIOMULTI0 >> 1] = r[REG_SIOMLT_SEND >> 1];
        r[REG_SIOMULTI1 >> 1] = (uint16_t) link->ownResponse;
        r[REG_SIOMULTI2 >> 1] = 0xFFFF;
        r[REG_SIOMULTI3 >> 1] = 0xFFFF;
        sio->rcnt |= 1;
        sio->siocnt = GBASIOMultiplayerClearBusy(sio->siocnt);
        sio->siocnt = GBASIOMultiplayerSetId(sio->siocnt, link->id);
        if (GBASIOMultiplayerIsIrq(sio->siocnt)) raiseIRQ(link, late);
        break;
    case KIND_NORMAL8:
        r[REG_SIODATA8 >> 1] = (r[REG_SIODATA8 >> 1] & 0xFF00) | (link->ownResponse & 0xFF);
        sio->siocnt = GBASIONormalClearStart(sio->siocnt);
        if (GBASIONormalIsIrq(sio->siocnt)) raiseIRQ(link, late);
        break;
    case KIND_NORMAL32:
        r[REG_SIODATA32_LO >> 1] = (uint16_t) link->ownResponse;
        r[REG_SIODATA32_HI >> 1] = (uint16_t) (link->ownResponse >> 16);
        sio->siocnt = GBASIONormalClearStart(sio->siocnt);
        if (GBASIONormalIsIrq(sio->siocnt)) raiseIRQ(link, late);
        break;
    }
    r[REG_SIOCNT >> 1] = sio->siocnt;
}

// The other side's transfer arriving here: answer it, then finish it.
static void replayDone(struct mTiming *t, void *context, uint32_t late) {
    (void) t;
    EmuNetLink *link = context;
    struct GBASIO *sio = link->d.p;
    uint16_t *r = io(link);
    switch (link->replayKind) {
    case KIND_MULTI:
        r[REG_SIOMULTI0 >> 1] = (uint16_t) link->replayWord;
        r[REG_SIOMULTI1 >> 1] = (uint16_t) link->replayResponse;
        r[REG_SIOMULTI2 >> 1] = 0xFFFF;
        r[REG_SIOMULTI3 >> 1] = 0xFFFF;
        sio->rcnt |= 1;
        sio->siocnt = GBASIOMultiplayerClearBusy(sio->siocnt);
        sio->siocnt = GBASIOMultiplayerSetId(sio->siocnt, link->id);
        if (GBASIOMultiplayerIsIrq(sio->siocnt)) raiseIRQ(link, late);
        break;
    case KIND_NORMAL8:
        r[REG_SIODATA8 >> 1] = (r[REG_SIODATA8 >> 1] & 0xFF00) | (link->replayWord & 0xFF);
        sio->siocnt = GBASIONormalClearStart(sio->siocnt);
        if (GBASIONormalIsIrq(sio->siocnt)) raiseIRQ(link, late);
        break;
    case KIND_NORMAL32:
        r[REG_SIODATA32_LO >> 1] = (uint16_t) link->replayWord;
        r[REG_SIODATA32_HI >> 1] = (uint16_t) (link->replayWord >> 16);
        sio->siocnt = GBASIONormalClearStart(sio->siocnt);
        if (GBASIONormalIsIrq(sio->siocnt)) raiseIRQ(link, late);
        break;
    }
    r[REG_SIOCNT >> 1] = sio->siocnt;
}

static void scheduleReplay(EmuNetLink *link);

/// Replays the other side's next transfer now; true if it takes time to finish.
static bool replayOneGB(EmuNetLink *link, const struct Transfer *x) {
    struct GBSIO *sio = &link->gb->sio;
    uint8_t *r = link->gb->memory.io;
    uint32_t response = 0xFF;   // not listening: the other side reads 0xFF
    bool listening = x->kind == KIND_GB && GBRegisterSCIsEnable(r[GB_REG_SC]) && !GBRegisterSCIsShiftClock(r[GB_REG_SC])
        && sio->remainingBits == 0;
    if (listening) {
        response = r[GB_REG_SB];
        // The core shifts the other side's byte in, a bit at a time, and raises the interrupt.
        sio->pendingSB = (uint8_t) x->word;
        sio->remainingBits = 8;
        sio->period = GBSIOCyclesPerTransfer[x->baud & 1];
        mTimingDeschedule(&link->gb->timing, &sio->event);
        mTimingSchedule(&link->gb->timing, &sio->event, sio->period * (2 - link->gb->doubleSpeed));
    }
    if (link->out.nResp < MAX_TRANSFERS) link->out.resp[link->out.nResp++] = response;
    return false;
}

static bool replayOne(EmuNetLink *link) {
    const struct Transfer *x = &link->replays[link->replayIndex++];
    if (link->gb) {
        link->replayed++;
        return replayOneGB(link, x);
    }
    struct GBASIO *sio = link->d.p;
    uint16_t *r = io(link);
    uint32_t response = 0xFFFFFFFF;
    int32_t cycles = 0;
    link->replayed++;
    if (x->kind == KIND_MULTI && sio->mode == SIO_MULTI) {
        response = r[REG_SIOMLT_SEND >> 1];
        sio->siocnt = GBASIOMultiplayerFillBusy(sio->siocnt);
        cycles = GBASIOCyclesPerTransfer[x->baud & 3][1];
    } else if (x->kind == KIND_NORMAL8 && sio->mode == SIO_NORMAL_8 && GBASIONormalIsStart(sio->siocnt)
               && !GBASIONormalIsSc(sio->siocnt)) {
        response = r[REG_SIODATA8 >> 1] & 0xFF;
        cycles = 1;
    } else if (x->kind == KIND_NORMAL32 && sio->mode == SIO_NORMAL_32 && GBASIONormalIsStart(sio->siocnt)
               && !GBASIONormalIsSc(sio->siocnt)) {
        response = r[REG_SIODATA32_LO >> 1] | (uint32_t) r[REG_SIODATA32_HI >> 1] << 16;
        cycles = 1;
    }
    if (link->out.nResp < MAX_TRANSFERS) link->out.resp[link->out.nResp++] = response;
    if (!cycles) return false;   // not listening: the word is lost, as on a console
    link->replayKind = x->kind;
    link->replayWord = x->word;
    link->replayResponse = r[REG_SIOMLT_SEND >> 1];
    if (x->kind == KIND_MULTI) link->replayResponse = response;
    if (mTimingIsScheduled(timing(link), &link->replayDoneEvent)) {
        mTimingDeschedule(timing(link), &link->replayDoneEvent);
    }
    mTimingSchedule(timing(link), &link->replayDoneEvent, cycles);
    return true;
}

/// Whether this game is ready for the other side's transfer `x`.
static bool listening(EmuNetLink *link, const struct Transfer *x) {
    if (link->gb) {
        uint8_t sc = link->gb->memory.io[GB_REG_SC];
        return GBRegisterSCIsEnable(sc) && !GBRegisterSCIsShiftClock(sc) && link->gb->sio.remainingBits == 0;
    }
    struct GBASIO *sio = link->d.p;
    if (x->kind == KIND_MULTI) return sio->mode == SIO_MULTI && !mTimingIsScheduled(timing(link), &link->replayDoneEvent);
    return GBASIONormalIsStart(sio->siocnt) && !GBASIONormalIsSc(sio->siocnt);
}

// The longest a transfer waits for this game to get ready for it: on a
// console the two games' timing is the same to the cycle, but here this game
// may be a little behind where the other side's was when it sent.
enum { READY_WAIT = 32768, READY_STEP = 128 };

static void replayNext(struct mTiming *t, void *context, uint32_t late) {
    (void) late;
    EmuNetLink *link = context;
    if (link->replayIndex < link->nReplays && !listening(link, &link->replays[link->replayIndex])
        && link->replayWaited < READY_WAIT) {
        link->replayWaited += READY_STEP;
        mTimingSchedule(t, &link->replayEvent, READY_STEP);
        return;
    }
    link->replayWaited = 0;
    replayOne(link);
    scheduleReplay(link);
}

static void scheduleReplay(EmuNetLink *link) {
    if (link->replayIndex >= link->nReplays) return;
    const struct Transfer *x = &link->replays[link->replayIndex];
    int64_t when = (int32_t) (link->frameStart + x->offset - (uint32_t) mTimingCurrentTime(timing(link)));
    // The other side's transfers keep their order, a transfer's length apart at
    // least, with a moment for the game to get ready for the next.
    if (when < 0) when = 0;
    int32_t until = -1;
    if (link->gb) {
        struct GBSIO *sio = &link->gb->sio;
        if (sio->remainingBits && mTimingIsScheduled(timing(link), &sio->event)) {
            until = mTimingUntil(timing(link), &sio->event)
                + (sio->remainingBits - 1) * sio->period * (2 - link->gb->doubleSpeed) + 256;
        }
    } else if (mTimingIsScheduled(timing(link), &link->replayDoneEvent)) {
        until = mTimingUntil(timing(link), &link->replayDoneEvent) + 256;
    }
    if (when < until) when = until;
    mTimingSchedule(timing(link), &link->replayEvent, (int32_t) when);
}

static uint16_t writeRegister(struct GBASIODriver *driver, uint32_t address, uint16_t value) {
    EmuNetLink *link = (EmuNetLink *) driver;
    struct GBASIO *sio = driver->p;
    if (address != REG_SIOCNT) return value;
    if (sio->mode == SIO_MULTI) {
        bool busy = GBASIOMultiplayerIsBusy(sio->siocnt);
        uint16_t kept = value & 0xFF03;
        // SI shows which end of the cable this is; SD that both are there.
        kept |= (link->id ? 0x0004 : 0) | 0x0008 | (sio->siocnt & 0x0030);
        if (busy) kept |= 0x0080;
        if ((value & 0x0080) && !busy && link->id == 0) {
            sio->siocnt = kept | 0x0080;
            link->ownKind = KIND_MULTI;
            link->ownResponse = nextResponse(link, KIND_MULTI);
            record(link, KIND_MULTI, (uint8_t) (value & 3), io(link)[REG_SIOMLT_SEND >> 1]);
            mTimingSchedule(timing(link), &link->ownEvent, GBASIOCyclesPerTransfer[value & 3][1]);
            return kept | 0x0080;
        }
        return kept;
    }
    if (sio->mode == SIO_NORMAL_8 || sio->mode == SIO_NORMAL_32) {
        uint16_t kept = value & 0xFF8B;
        // SI: the other end's SO.
        if (link->id) kept |= (link->peerSiocnt & 0x0008) ? 0x0004 : 0;
        bool running = mTimingIsScheduled(timing(link), &link->ownEvent);
        if ((value & 0x0081) == 0x0081 && !running) {
            enum Kind kind = sio->mode == SIO_NORMAL_8 ? KIND_NORMAL8 : KIND_NORMAL32;
            uint16_t *r = io(link);
            uint32_t word = kind == KIND_NORMAL8 ? (r[REG_SIODATA8 >> 1] & 0xFF)
                : (r[REG_SIODATA32_LO >> 1] | (uint32_t) r[REG_SIODATA32_HI >> 1] << 16);
            link->ownKind = (uint8_t) kind;
            link->ownResponse = nextResponse(link, kind);
            record(link, (uint8_t) kind, 0, word);
            sio->siocnt = kept;
            mTimingSchedule(timing(link), &link->ownEvent, normalCycles(value));
        }
        return kept;
    }
    return value;
}

static void writeSB(struct GBSIODriver *driver, uint8_t value) { (void) driver; (void) value; }

static uint8_t writeSC(struct GBSIODriver *driver, uint8_t value) {
    EmuNetLink *link = linkOfGB(driver);
    if (GBRegisterSCIsEnable(value) && GBRegisterSCIsShiftClock(value)) {
        // The core clocks the byte out and the other side's answer in.
        driver->p->pendingSB = (uint8_t) nextResponse(link, KIND_GB);
        record(link, KIND_GB, GBRegisterSCGetClockSpeed(value), link->gb->memory.io[GB_REG_SB]);
    }
    return value;
}

static bool unload(struct GBASIODriver *driver) {
    EmuNetLink *link = (EmuNetLink *) driver;
    struct mTiming *t = timing(link);
    if (mTimingIsScheduled(t, &link->ownEvent)) mTimingDeschedule(t, &link->ownEvent);
    if (mTimingIsScheduled(t, &link->replayDoneEvent)) mTimingDeschedule(t, &link->replayDoneEvent);
    return true;
}

EmuNetLink *emu_netlink_create(EmuCore *emu, int player, int delay) {
    struct mCore *core = emu_mgba_core(emu);
    if (!core || (core->platform(core) != mPLATFORM_GBA && core->platform(core) != mPLATFORM_GB) || player < 0 || player > 1 || delay < 1 || delay >= RING / 2) {
        return NULL;
    }
    EmuNetLink *link = calloc(1, sizeof(EmuNetLink));
    if (!link) return NULL;
    link->emu = emu;
    if (core->platform(core) == mPLATFORM_GB) link->gb = core->board;
    else link->gba = core->board;
    link->id = player;
    link->delay = (uint32_t) delay;
    link->peerMulti = 0xFFFF;
    link->peer32 = 0xFFFFFFFF;
    link->d.writeRegister = writeRegister;
    link->d.unload = unload;
    struct mTimingEvent *events[] = { &link->ownEvent, &link->replayEvent, &link->replayDoneEvent };
    void (*callbacks[])(struct mTiming *, void *, uint32_t) = { ownDone, replayNext, replayDone };
    const char *names[] = { "PocketPlay link: own transfer", "PocketPlay link: replay", "PocketPlay link: replay done" };
    for (int i = 0; i < 3; i++) {
        events[i]->context = link;
        events[i]->callback = callbacks[i];
        events[i]->name = names[i];
        events[i]->priority = 0x80;
    }
    if (link->gb) {
        link->gbd.writeSB = writeSB;
        link->gbd.writeSC = writeSC;
        GBSIOSetDriver(&link->gb->sio, &link->gbd);
    } else {
        GBASIOSetDriver(&link->gba->sio, &link->d, SIO_MULTI);
        GBASIOSetDriver(&link->gba->sio, &link->d, SIO_NORMAL_32);
    }
    return link;
}

bool emu_netlink_ready(const EmuNetLink *link) {
    if (!link) return false;
    if (link->frame < link->delay) return true;
    uint32_t want = link->frame - link->delay;
    return link->have[want % RING] && link->peer[want % RING].frame == want;
}

static void put16(uint8_t **p, uint16_t v) { (*p)[0] = (uint8_t) v; (*p)[1] = (uint8_t) (v >> 8); *p += 2; }
static void put32(uint8_t **p, uint32_t v) { put16(p, (uint16_t) v); put16(p, (uint16_t) (v >> 16)); }
static uint16_t get16(const uint8_t **p) { uint16_t v = (uint16_t) ((*p)[0] | (*p)[1] << 8); *p += 2; return v; }
static uint32_t get32(const uint8_t **p) { uint32_t lo = get16(p); return lo | (uint32_t) get16(p) << 16; }

static size_t encode(const struct Packet *x, uint8_t *out, size_t capacity) {
    size_t need = 18 + (size_t) x->nInit * 10 + (size_t) x->nResp * 4;
    if (capacity < need) return 0;
    uint8_t *p = out;
    *p++ = 'P'; *p++ = 'L'; *p++ = 1; *p++ = 1;
    put32(&p, x->frame);
    put16(&p, x->siocnt);
    put16(&p, x->multiSend);
    put32(&p, x->data32);
    *p++ = x->nInit;
    *p++ = x->nResp;
    for (int i = 0; i < x->nInit; i++) {
        put32(&p, x->init[i].offset);
        *p++ = x->init[i].kind;
        *p++ = x->init[i].baud;
        put32(&p, x->init[i].word);
    }
    for (int i = 0; i < x->nResp; i++) put32(&p, x->resp[i]);
    return (size_t) (p - out);
}

size_t emu_netlink_run_frame(EmuNetLink *link, uint8_t *packet, size_t capacity) {
    if (!emu_netlink_ready(link)) return 0;
    link->cur = link->frame >= link->delay ? &link->peer[(link->frame - link->delay) % RING] : NULL;
    if (link->cur) {
        link->peerSiocnt = link->cur->siocnt;
        link->peerMulti = link->cur->multiSend;
        link->peer32 = link->cur->data32;
        enqueueAnswers(link, link->cur);
    }
    memset(&link->out, 0, offsetof(struct Packet, init));
    link->out.frame = link->frame;
    link->ownIndex = 0;
    link->frameStart = (uint32_t) mTimingCurrentTime(timing(link));
    // Last frame's leftovers first, as soon as they can be.
    int left = 0;
    for (int i = link->replayIndex; i < link->nReplays && left < MAX_TRANSFERS; i++) {
        link->replays[left] = link->replays[i];
        link->replays[left++].offset = 0;
    }
    link->nReplays = left;
    link->replayIndex = 0;
    for (int i = 0; link->cur && i < link->cur->nInit; i++) link->replays[link->nReplays++] = link->cur->init[i];
    if (mTimingIsScheduled(timing(link), &link->replayEvent)) mTimingDeschedule(timing(link), &link->replayEvent);
    scheduleReplay(link);

    emu_run_frame(link->emu);

    if (link->cur) link->have[(link->frame - link->delay) % RING] = false;

    if (link->gb) {
        link->out.siocnt = link->gb->memory.io[GB_REG_SC];
        link->out.multiSend = link->gb->memory.io[GB_REG_SB];
        link->out.data32 = link->out.multiSend;
    } else {
        uint16_t *r = io(link);
        link->out.siocnt = link->d.p->siocnt;
        link->out.multiSend = r[REG_SIOMLT_SEND >> 1];
        link->out.data32 = r[REG_SIODATA32_LO >> 1] | (uint32_t) r[REG_SIODATA32_HI >> 1] << 16;
    }
    link->frame++;
    link->cur = NULL;
    return encode(&link->out, packet, capacity);
}

bool emu_netlink_receive(EmuNetLink *link, const uint8_t *data, size_t length) {
    if (!link || length < 18 || data[0] != 'P' || data[1] != 'L' || data[2] != 1 || data[3] != 1) return false;
    const uint8_t *p = data + 4;
    struct Packet x;
    x.frame = get32(&p);
    x.siocnt = get16(&p);
    x.multiSend = get16(&p);
    x.data32 = get32(&p);
    x.nInit = *p++;
    x.nResp = *p++;
    if (x.nInit > MAX_TRANSFERS || x.nResp > MAX_TRANSFERS || length != 18 + (size_t) x.nInit * 10 + (size_t) x.nResp * 4) {
        return false;
    }
    // Only frames this side still needs, and not so far ahead they'd overwrite one it does.
    uint32_t oldest = link->frame >= link->delay ? link->frame - link->delay : 0;
    if (x.frame < oldest || x.frame >= oldest + RING) return false;
    for (int i = 0; i < x.nInit; i++) {
        x.init[i].offset = get32(&p);
        x.init[i].kind = *p++;
        x.init[i].baud = *p++;
        x.init[i].word = get32(&p);
    }
    for (int i = 0; i < x.nResp; i++) x.resp[i] = get32(&p);
    link->peer[x.frame % RING] = x;
    link->have[x.frame % RING] = true;
    return true;
}

uint32_t emu_netlink_frame(const EmuNetLink *link) { return link ? link->frame : 0; }

void emu_netlink_counts(const EmuNetLink *link, uint32_t *started, uint32_t *replayed) {
    if (started) *started = link ? link->started : 0;
    if (replayed) *replayed = link ? link->replayed : 0;
}

void emu_netlink_destroy(EmuNetLink *link) {
    if (!link) return;
    if (mTimingIsScheduled(timing(link), &link->replayEvent)) mTimingDeschedule(timing(link), &link->replayEvent);
    if (link->gb) {
        GBSIOSetDriver(&link->gb->sio, NULL);
    } else {
        unload(&link->d);
        GBASIOSetDriver(&link->gba->sio, NULL, SIO_MULTI);
        GBASIOSetDriver(&link->gba->sio, NULL, SIO_NORMAL_32);
    }
    free(link);
}
