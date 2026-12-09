// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Two GBA games joined by a link cable, run on one thread. mGBA's lockstep
// asks its host to put a player to sleep ("wait") or wake it ("signal",
// posted cycles); here sleeping just means the scheduler below skips that
// player until it's woken. Written for PocketPlay after the callbacks mGBA's
// own multiplayer window provides (src/platform/qt/MultiplayerController.cpp).

#include "EmuLink.h"

#include <mgba/core/core.h>
#include <mgba/core/lockstep.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/sio.h>
#include <mgba/internal/gba/sio/lockstep.h>
#include <stdlib.h>

struct mCore *emu_mgba_core(EmuCore *emu);

struct EmuLink {
    struct GBASIOLockstep lockstep;   // its `d` (the mLockstep) comes first
    struct GBASIOLockstepNode nodes[2];
    struct mCore *cores[2];
    int awake[2];
    int32_t posted[2];
    unsigned waitMask;
};

static EmuLink *linkOf(struct mLockstep *lockstep) { return (EmuLink *) lockstep->context; }

static void wake(EmuLink *link, int id) { link->awake[id] = 1; }
static void sleepPlayer(EmuLink *link, int id) { link->awake[id] = 0; }

static bool lsSignal(struct mLockstep *lockstep, unsigned mask) {
    EmuLink *link = linkOf(lockstep);
    link->waitMask &= ~mask;
    if (!link->waitMask && link->awake[0] < 1) {
        wake(link, 0);
        return true;
    }
    return false;
}

static bool lsWait(struct mLockstep *lockstep, unsigned mask) {
    EmuLink *link = linkOf(lockstep);
    link->waitMask |= mask;
    if (link->awake[0] > 0) {
        sleepPlayer(link, 0);
        return true;
    }
    return false;
}

static void lsAddCycles(struct mLockstep *lockstep, int id, int32_t cycles) {
    EmuLink *link = linkOf(lockstep);
    if (cycles < 0) return;
    if (id == 0) {
        if (link->nodes[1].d.p && link->nodes[1].d.p->mode > SIO_MULTI) return;
        link->posted[1] += cycles;
        if (link->awake[1] < 1) link->nodes[1].nextEvent += link->posted[1];
        wake(link, 1);
    } else {
        link->posted[id] += cycles;
    }
}

static int32_t lsUseCycles(struct mLockstep *lockstep, int id, int32_t cycles) {
    EmuLink *link = linkOf(lockstep);
    link->posted[id] -= cycles;
    if (link->posted[id] <= 0) sleepPlayer(link, id);
    return link->posted[id];
}

static int32_t lsUnusedCycles(struct mLockstep *lockstep, int id) {
    return linkOf(lockstep)->posted[id];
}

static void lsUnload(struct mLockstep *lockstep, int id) {
    EmuLink *link = linkOf(lockstep);
    if (id) {
        link->posted[id] = 0;
        link->waitMask &= ~(1u << id);
        if (!link->waitMask && link->awake[0] < 1) wake(link, 0);
    } else {
        if (link->lockstep.players[0]) link->posted[1] += link->lockstep.players[0]->eventDiff;
        if (link->awake[1] < 1) {
            link->nodes[1].nextEvent += link->posted[1];
            wake(link, 1);
        }
    }
}

EmuLink *emu_link_create(EmuCore *first, EmuCore *second) {
    struct mCore *a = emu_mgba_core(first), *b = emu_mgba_core(second);
    if (!a || !b || a == b || a->platform(a) != mPLATFORM_GBA || b->platform(b) != mPLATFORM_GBA) return NULL;
    EmuLink *link = calloc(1, sizeof(EmuLink));
    if (!link) return NULL;
    link->cores[0] = a;
    link->cores[1] = b;
    link->awake[0] = link->awake[1] = 1;
    mLockstepInit(&link->lockstep.d);
    GBASIOLockstepInit(&link->lockstep);
    struct mLockstep *d = &link->lockstep.d;
    d->context = link;
    d->signal = lsSignal;
    d->wait = lsWait;
    d->addCycles = lsAddCycles;
    d->useCycles = lsUseCycles;
    d->unusedCycles = lsUnusedCycles;
    d->unload = lsUnload;
    for (int i = 0; i < 2; i++) {
        struct GBA *gba = link->cores[i]->board;
        GBASIOLockstepNodeCreate(&link->nodes[i]);
        GBASIOLockstepAttachNode(&link->lockstep, &link->nodes[i]);
        GBASIOSetDriver(&gba->sio, &link->nodes[i].d, SIO_MULTI);
        GBASIOSetDriver(&gba->sio, &link->nodes[i].d, SIO_NORMAL_32);
    }
    return link;
}

void emu_link_run_frame(EmuLink *link) {
    if (!link) return;
    struct mCore *p1 = link->cores[0], *p2 = link->cores[1];
    uint32_t start1 = p1->frameCounter(p1), start2 = p2->frameCounter(p2);
    // Enough slices for a few frames even if something goes wrong.
    for (long guard = 0; guard < 4000000; guard++) {
        bool done1 = p1->frameCounter(p1) != start1;
        bool done2 = p2->frameCounter(p2) != start2;
        if (done1 && (done2 || link->awake[1] < 1)) break;
        bool run1 = link->awake[0] > 0 && !done1;
        // Player 2 keeps to player 1's frames, unless player 1 is waiting on it.
        bool run2 = link->awake[1] > 0 && (!done2 || link->awake[0] < 1);
        if (!run1 && !run2) {
            if (link->awake[0] < 1) { wake(link, 0); continue; }
            break;
        }
        if (run1) p1->runLoop(p1);
        if (run2) p2->runLoop(p2);
    }
}

void emu_link_destroy(EmuLink *link) {
    if (!link) return;
    for (int i = 1; i >= 0; i--) {
        struct GBA *gba = link->cores[i]->board;
        GBASIOSetDriver(&gba->sio, NULL, SIO_MULTI);
        GBASIOSetDriver(&gba->sio, NULL, SIO_NORMAL_32);
        GBASIOLockstepDetachNode(&link->lockstep, &link->nodes[i]);
    }
    mLockstepDeinit(&link->lockstep.d);
    free(link);
}
